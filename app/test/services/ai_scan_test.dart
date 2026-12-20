@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:finny/core/classifier.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/ai/ai_scan.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/import/csv_import_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/services/sync/sync_projection.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/ai/ai_scan_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late AppState state;
  late Database db;
  late int food, travel;
  final now = DateTime(2026, 12, 20);
  final calls = <String>[];

  setUp(() async {
    calls.clear();
    db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
    state = AppState(
      repo: Repository(db),
      settingsStore: MemorySettingsStore(
        const AppSettings(activeAiId: 'legacy',
          aiProfiles: [AiConfig(baseUrl: 'https://example.invalid/v1', model: 'test', apiKey: 'fake',
              scanConcurrency: 1, scanBatchSize: 1)]),
      ),
      clock: () => now,
      aiCall: (_, note, names) async {
        final firstTimeout = note == '首次超时' && !calls.contains(note);
        calls.add(note);
        if (firstTimeout) {
          throw AiException.local('Messages · 请求超时（60 秒）');
        }
        if (note.startsWith('私密')) {
          final client = AiClassifierClient(state.settings.activeAi!, client: MockClient((r) async {
            if (r.url.path.endsWith('/messages')) return http.Response('unknown endpoint', 404);
            return http.Response.bytes(utf8.encode(jsonEncode({
              'error': {'code': 'invalid_api_key', 'message': 'Bearer fake / $note / secret-value'},
            })), 401);
          }));
          try {
            return await client.classify(note, names);
          } finally {
            client.close();
          }
        }
        if (note.startsWith('失败')) throw const SocketException('offline');
        if (note == '未知') return null;
        return const AiChoice('餐饮', []);
      },
    );
    await state.init();
    food = state.categories.firstWhere((c) => c.name == '餐饮').id;
    travel = state.categories.firstWhere((c) => c.name == '交通').id;
  });

  tearDown(() async {
    state.dispose();
    await db.close();
  });

  Future<int> add(String note, ClassSource source, {EntryOrigin origin = EntryOrigin.manual,
      DateTime? date, int? category}) => state.repo.saveTxn(TxnDraft(
    note: note, time: date ?? now, categoryId: category ?? travel,
    amount: 1890, origin: origin, classSource: source,
  ));

  const parallel = AiConfig(baseUrl: 'https://example.invalid/v1', model: 'test', apiKey: 'fake');

  Future<void> seed(int count, {int? unique}) async {
    final batch = db.batch();
    for (var i = 0; i < count; i++) {
      batch.insert('transactions', {
        'amount': 100, 'note': '消费${i % (unique ?? count)}', 'category_id': travel,
        'class_source': 'fallback', 'occurred_at': now.millisecondsSinceEpoch, 'created_at': now.millisecondsSinceEpoch,
      });
    }
    await batch.commit(noResult: true);
  }

  test('923 笔去重为 701 条备注，5 并发 71 批，先完成的请求立即补位且预览顺序稳定', () async {
    await seed(923, unique: 701);
    final first = Completer<void>();
    var active = 0, peak = 0, sent = 0;
    final seen = <String>{};
    final scan = await AiScan.prepare(state.repo, parallel, (notes, names) async {
      active++;
      if (active > peak) peak = active;
      sent++;
      expect(notes.length, sent == 71 ? 1 : 10);
      for (final note in notes) {
        expect(seen.add(note), isTrue);
      }
      if (sent == 1) {
        await first.future;
      } else {
        if (sent == 6) first.complete();
        await Future<void>.value();
      }
      active--;
      return [for (final note in notes) note.endsWith('1') ? '餐饮' : '交通'];
    });
    expect(scan.batchCount, 71);
    expect(scan.requestCount, 701);
    await scan.run(() {}).timeout(const Duration(seconds: 5));
    expect(peak, 5);
    expect(sent, 71);
    expect(seen, hasLength(701));
    expect(scan.results, hasLength(923));
    expect(scan.processedNotes, 701);
    expect(scan.inFlight, 0);
    expect(scan.remainingSeconds, 0);
    expect(scan.results.map((r) => r.txn.id), List.generate(923, (i) => 923 - i));
    for (final r in scan.results) {
      expect(r.proposed.id, r.txn.note.endsWith('1') ? food : travel);
    }
    expect((await state.prepareAiScan()).total, 923);
    scan.results.firstWhere((r) => r.changed).accept = false;
    expect(await scan.apply(), 923);
    expect((await state.prepareAiScan()).total, 0);
  });

  test('429 降低后续并发，不重发失败批次，部分有效的批次只保留有效结果', () async {
    await seed(100);
    var calls = 0;
    final locked = Completer<void>();
    late AiScan scan;
    scan = await AiScan.prepare(state.repo, parallel, (notes, names) async {
      final index = ++calls;
      if (index == 1) throw AiException('限流', retryAfter: Duration.zero, scanReason: 'HTTP 429');
      if (index <= 5) {
        await locked.future;
      } else {
        expect(scan.inFlight, lessThanOrEqualTo(2));
      }
      return [for (var i = 0; i < notes.length; i++) index == 2 && i == 0 ? null : '餐饮'];
    });
    final done = scan.run(() {
      if (!locked.isCompleted) locked.complete();
    });
    await done;
    expect(calls, 10);
    expect(scan.concurrency, 2);
    expect(scan.failed, 11);
    expect(scan.failureReasons['HTTP 429'], 10);
    expect(scan.results, hasLength(89));
    expect(await scan.apply(), 89);
    expect((await state.prepareAiScan()).total, 11);
  });

  test('手动停止解除限流等待，只收齐在途结果，不提前允许写入', () async {
    await seed(80);
    final gate = Completer<void>();
    var calls = 0;
    final scan = await AiScan.prepare(state.repo, parallel, (notes, names) async {
      if (++calls == 1) throw AiException('限流', retryAfter: const Duration(seconds: 60));
      await gate.future;
      return List.filled(notes.length, '餐饮');
    });
    final done = scan.run(() {});
    await Future<void>.delayed(Duration.zero);
    expect(scan.waitSeconds, greaterThan(0));
    expect(scan.inFlight, 4);
    await expectLater(scan.apply(), throwsStateError);
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    scan.stop();
    await done.timeout(const Duration(seconds: 2));
    expect(calls, 5);
    expect(scan.completed, 50);
    expect(scan.failed, 10);
    expect(scan.results, hasLength(40));
  });

  test('连续三个整批失败，暂停后仍收齐迟到的成功结果', () async {
    await seed(140);
    final gate = Completer<void>();
    var sent = 0;
    final scan = await AiScan.prepare(state.repo, parallel, (notes, names) async {
      if (++sent <= 3) throw const SocketException('offline');
      await gate.future;
      return List.filled(notes.length, '餐饮');
    });
    final done = scan.run(() {});
    await Future<void>.delayed(Duration.zero);
    expect(scan.failedRepeatedly, isTrue);
    expect(scan.inFlight, greaterThan(0));
    final before = sent;
    gate.complete();
    await done;
    expect(sent, before);
    expect(scan.completed, sent * 10);
    expect(scan.failed, 30);
    expect(scan.results, hasLength((sent - 3) * 10));
  });

  test('跨月去重，保护手动分类，确认前不落库，确认后跳过已审记录', () async {
    await add('午餐', ClassSource.manual, origin: EntryOrigin.imported, date: DateTime(2024, 2));
    await add('午餐', ClassSource.rule, origin: EntryOrigin.subscription);
    await add('早餐', ClassSource.keyword, category: food);
    await add('咖啡', ClassSource.history);
    await add('甜点', ClassSource.fallback);
    await add('手动', ClassSource.manual);
    await add('已识别', ClassSource.ai);
    await add('  ', ClassSource.fallback);
    final original = await db.query('transactions');
    final scan = await state.prepareAiScan();
    expect(calls, isEmpty);
    expect(scan.total, 5);
    expect(scan.requestCount, 4);
    expect(scan.skipped, 3);
    await scan.run(() {});
    expect(calls, unorderedEquals(['午餐', '早餐', '咖啡', '甜点']));
    expect(await db.query('transactions'), original);
    scan.results.singleWhere((r) => r.txn.origin == EntryOrigin.imported).accept = false;
    expect(await scan.apply(), 5);
    expect(await scan.apply(), 0);
    final saved = await db.query('transactions', orderBy: 'id');
    expect(saved.first['class_source'], 'aiKept');
    expect(saved.first['category_id'], travel);
    expect(saved[1]['origin'], 'subscription');
    expect(saved[1]['category_id'], food);
    expect(saved[2]['class_source'], 'ai');
    for (var i = 0; i < saved.length; i++) {
      for (final column in ['amount', 'occurred_at', 'note', 'origin', 'sync_id']) {
        expect(saved[i][column], original[i][column]);
      }
    }
    expect((await state.prepareAiScan()).requestCount, 0);
    final doc = jsonDecode(utf8.decode(await BackupService(state).export()));
    final synced = projectLedger(doc);
    expect(synced['t:${saved.first['sync_id']}']!['class_source'], 'aiKept');
    expect(await state.repo.learnedMappings(), isEmpty);
  });

  test('请求失败、无效回复和扫描期间的人工修改不写入错误标记', () async {
    await add('失败', ClassSource.fallback);
    await add('未知', ClassSource.history);
    final edited = await add('改过', ClassSource.rule);
    await add('早餐', ClassSource.keyword);
    final scan = await state.prepareAiScan();
    await scan.run(() {});
    expect(scan.failed, 2);
    await db.update('transactions', {'class_source': 'manual'}, where: 'id=?', whereArgs: [edited]);
    expect(await scan.apply(), 1);
    expect((await state.prepareAiScan()).requestCount, 2);
  });

  test('部分失败仅重复发送仍失败的备注，保留预览选择，停止后再次重试不会漏掉未发项', () async {
    for (final note in ['未发', '丙', '乙', '甲', '甲', '成功']) {
      await add(note, ClassSource.fallback);
    }
    var phase = 0;
    final scan = await AiScan.prepare(state.repo, state.settings.activeAi!, (notes, names) async {
      final note = notes.single;
      calls.add(note);
      if (phase == 0 && note != '成功') return [null];
      if (phase == 2 && note == '乙') throw AiException.local('HTTP 503');
      return ['餐饮'];
    });
    await scan.run(() {});
    expect(scan.failedRepeatedly, isTrue);
    expect(scan.failed, 4);
    expect(scan.failedNoteCount, 3);
    expect(scan.completed, 5);
    final kept = scan.results.single..accept = false;
    phase = 1;
    calls.clear();
    await scan.retryFailed(scan.stop);
    expect(calls, ['甲']);
    expect(scan.failed, 2);
    expect(scan.completed, 5);
    expect(scan.results, hasLength(3));
    phase = 2;
    calls.clear();
    await scan.retryFailed(() {});
    expect(calls, ['乙', '丙']);
    expect(scan.failureReasons, {'HTTP 503': 1});
    expect(scan.processedNotes, 2);
    expect(scan.remainingSeconds, 0);
    phase = 3;
    calls.clear();
    await scan.retryFailed(() {});
    await scan.retryFailed(() {});
    expect(calls, ['乙']);
    expect(scan.failed, 0);
    expect(scan.failureReasons, isEmpty);
    expect(scan.results.map((r) => r.txn.id).toSet(), hasLength(5));
    expect(scan.results.first, same(kept));
    expect(kept.accept, isFalse);
    expect((await state.prepareAiScan()).total, 6);
    expect(await scan.apply(), 5);
    expect((await state.prepareAiScan()).total, 1);
  });

  test('并发批量重试去重，排除已成功备注，重试期间禁止并行提交', () async {
    await seed(60, unique: 40);
    var retry = false;
    final gate = Completer<void>();
    final retried = <String>[];
    final scan = await AiScan.prepare(state.repo, parallel, (notes, names) async {
      if (!retry) {
        return [for (final n in notes) int.parse(n.substring(2)).isOdd ? null : '餐饮'];
      }
      retried.addAll(notes);
      await gate.future;
      return List.filled(notes.length, '餐饮');
    });
    await scan.run(() {});
    expect(scan.failed, 30);
    expect(scan.failedNoteCount, 20);
    retry = true;
    final done = scan.retryFailed(() {});
    expect(scan.inFlight, 2);
    await expectLater(scan.retryFailed(() {}), throwsStateError);
    await expectLater(scan.apply(), throwsStateError);
    gate.complete();
    await done;
    expect(retried, unorderedEquals([for (var i = 1; i < 40; i += 2) '消费$i']));
    expect(scan.completed, 60);
    expect(scan.failed, 0);
    expect(scan.results, hasLength(60));
  });

  test('停止时只提交已经预览的结果，未完成项目可继续扫描', () async {
    for (final note in ['早餐', '中餐', '晚餐']) {
      await add(note, ClassSource.fallback);
    }
    final scan = await state.prepareAiScan();
    await scan.run(scan.stop);
    expect(scan.completed, 1);
    expect(await scan.apply(), 1);
    expect((await state.prepareAiScan()).total, 2);
  });

  test('未保存 AI 配置不能扫描，连续失败后停止请求', () async {
    for (var i = 0; i < 4; i++) {
      await add('失败$i', ClassSource.keyword);
    }
    final scan = await state.prepareAiScan();
    await scan.run(() {});
    expect(calls, hasLength(3));
    expect(scan.failedRepeatedly, isTrue);
    expect(await scan.apply(), 0);
    await state.updateSettings(const AppSettings());
    await expectLater(state.prepareAiScan(), throwsStateError);
  });

  test('手动指定的导入分类和事后修改过的旧版导入记录不会被扫描', () async {
    final dir = await Directory.systemTemp.createTemp('finny-ai-test-');
    try {
      final service = CsvImportService(state,
          backup: BackupService(state, previous: File('${dir.path}/previous.json')));
      final p = await service.preview(CsvSource.parse(utf8.encode(
          '时间,类型,金额,币种,分类,备注\n2026-12-01,支出,10,CNY,购物,礼物\n2026-12-02,支出,2,CNY,交通,地铁')));
      p.selectCategory('购物', travel);
      await service.append(p);
      await db.update('transactions', {'category_id': food}, where: "note = '地铁'");
      expect((await state.prepareAiScan()).total, 0);
    } finally {
      await dir.delete(recursive: true);
    }
  });

  testWidgets('手机展示批数、并发和速度，停止后等待在途结果再预览', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    final gate = Completer<void>();
    final preview = AppState(
      repo: state.repo,
      settingsStore: MemorySettingsStore(const AppSettings(activeAiId: 'legacy', aiProfiles: [parallel])),
      clock: () => now,
      aiCall: (_, note, names) async {
        if (int.parse(note.substring(2)) < 60) await gate.future;
        return const AiChoice('餐饮', []);
      },
    );
    addTearDown(preview.dispose);
    await tester.runAsync(() async {
      await seed(70);
      await preview.init();
    });
    await tester.pumpWidget(MaterialApp(home: AiScanPage(state: preview)));
    await tester.runAsync(() async { await db.query('transactions'); await db.query('transactions'); });
    await tester.pumpAndSettle();
    expect(find.textContaining('共 7 批'), findsOneWidget);
    await tester.tap(find.text('开始扫描'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.textContaining('预计剩余'), findsOneWidget);
    expect(find.textContaining('当前并发 5'), findsOneWidget);
    await tester.tap(find.text('停止并预览已有结果'));
    await tester.pump();
    expect(find.textContaining('等待已发送'), findsOneWidget);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('识别成功 60 笔'), findsOneWidget);
    expect(find.textContaining('未扫描 10 笔'), findsOneWidget);
  });

  testWidgets('连续失败显示实际兜底协议和 HTTP 原因，合并同类错误且不回显密钥和备注', (tester) async {
    await tester.runAsync(() async {
      for (final note in ['未扫描', '私密一', '私密二', '私密三', '私密三']) {
        await add(note, ClassSource.keyword);
      }
    });
    await tester.pumpWidget(MaterialApp(home: AiScanPage(state: state)));
    await tester.runAsync(() async { await db.query('transactions'); await db.query('transactions'); });
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始扫描'));
    await tester.pumpAndSettle();
    expect(calls, hasLength(3));
    expect(find.textContaining('失败 4 笔，未扫描 1 笔'), findsOneWidget);
    expect(find.textContaining('连续 3 次识别失败'), findsOneWidget);
    expect(find.textContaining('4 笔 · Chat · HTTP 401'), findsOneWidget);
    expect(find.textContaining('密钥'), findsOneWidget);
    for (final private in ['私密', 'fake', 'secret-value']) {
      expect(find.textContaining(private), findsNothing);
    }
  });

  testWidgets('预览页只重试超时项并保留此前取消勾选的结果', (tester) async {
    await tester.runAsync(() async {
      await add('早餐', ClassSource.keyword);
      await add('首次超时', ClassSource.keyword);
      await add('首次超时', ClassSource.keyword);
    });
    await tester.pumpWidget(MaterialApp(home: AiScanPage(state: state)));
    await tester.runAsync(() async { await db.query('transactions'); await db.query('transactions'); });
    await tester.pumpAndSettle();
    expect(find.textContaining('每次请求超时 60 秒'), findsOneWidget);
    await tester.tap(find.text('开始扫描'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    await tester.tap(find.text('仅重试失败项（2 笔）'));
    await tester.pumpAndSettle();
    expect(calls, ['首次超时', '早餐', '首次超时']);
    expect(find.text('识别成功 3 笔'), findsOneWidget);
    expect(find.textContaining('仅重试失败项'), findsNothing);
    expect(find.textContaining('改分类 2 笔'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.widgetWithText(CheckboxListTile, '早餐')).value, isFalse);
  });

  testWidgets('进入页面不调用 AI，预览时能保留原分类', (tester) async {
    await tester.runAsync(() => add('早餐', ClassSource.keyword));
    await tester.pumpWidget(MaterialApp(home: AiScanPage(state: state)));
    await tester.runAsync(() async { await db.query('transactions'); await db.query('transactions'); });
    await tester.pumpAndSettle();
    expect(calls, isEmpty);
    await tester.tap(find.text('开始扫描'));
    await tester.pumpAndSettle();
    expect(find.text('早餐'), findsOneWidget);
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pumpAndSettle();
    expect(find.textContaining('改分类 0 笔'), findsOneWidget);
    expect(calls, ['早餐']);
  });
}
