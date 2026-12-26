@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/import/csv_import_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/services/sync/sync_config.dart';
import 'package:finny/services/sync/sync_controller.dart';
import 'package:finny/services/sync/sync_transport.dart';
import 'package:finny/state/app_state.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Drive implements SyncTransport {
  final files = <String, String>{};
  @override
  Future<List<String>> list() async => files.keys.toList();
  @override
  Future<Map<String, dynamic>> read(String name) async => jsonDecode(files[name]!);
  @override
  Future<void> write(String name, Map<String, dynamic> data) async => files[name] = jsonEncode(data);
  @override
  void close() {}
}

/// 把订阅日期改回旧版的本地零点时间戳。
void _oldDates(Map<String, dynamic> row) {
  for (final field in ['start_date', 'next_due']) {
    final key = row[field] as int;
    row[field] = DateTime(key ~/ 10000, key ~/ 100 % 100, key % 100).millisecondsSinceEpoch;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  const config = SyncConfig(endpoint: SyncConfig.jianguoyun, username: 'test@example.invalid',
      password: 'test-application-password', passphrase: 'testing-passphrase', autoSync: false);
  final now = DateTime(2026, 12, 12, 12);
  late Directory temp;
  late String path;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('finny-upgrade-');
    path = '${temp.path}/finny.db';
  });
  tearDown(() => temp.delete(recursive: true));

  Future<AppState> open([String? at]) async {
    final state = AppState(
      repo: Repository(await FinnyDatabase.open(databaseFactoryFfi, at ?? path)),
      settingsStore: MemorySettingsStore(),
      clock: () => now,
    );
    await state.init();
    return state;
  }

  Future<void> close(AppState s) async {
    s.dispose();
    await s.repo.db.close();
  }

  Future<void> subscribe(AppState s) => s.saveSubscription(SubscriptionDraft(
        name: '会员', icon: '云', color: 1, amountCents: 2600, cycleUnit: CycleUnit.month,
        startDate: DateTime(2026, 1, 31), nextDue: now, autoRecord: false));

  Future<void> spend(AppState s, String note) => s.save(TxnDraft(
        amount: 1200, note: note, categoryId: s.categories.first.id, time: now, classSource: ClassSource.manual));

  Future<void> sync(SyncController c) async {
    final p = await c.preview(config);
    expect(p.conflicts, isEmpty);
    await c.confirm(p, {});
  }

  /// 还原成 v3 的结构：时间戳日期，基线整份存在一行里。
  Future<void> downgradeToV3() async {
    final db = await databaseFactoryFfi.openDatabase(path);
    for (final row in await db.query('subscriptions')) {
      final old = {...row};
      _oldDates(old);
      await db.update('subscriptions', old, where: 'id = ?', whereArgs: [row['id']]);
    }
    final rows = {
      for (final r in await db.query('sync_rows')) r['key'] as String: jsonDecode(r['version'] as String),
    };
    for (final e in rows.entries) {
      if (e.key.startsWith('s:')) _oldDates(e.value['d']);
    }
    final states = await db.query('sync_state');
    if (states.isNotEmpty) {
      final state = jsonDecode(states.single['document'] as String) as Map..remove('revision');
      await db.update('sync_state', {'document': jsonEncode({...state, 'rows': rows})});
    }
    await db.execute('DROP TABLE sync_rows');
    await db.setVersion(3);
    await db.close();
  }

  test('v3 账本升级后日期、账单和同步进度不变，原文件留有副本', () async {
    final drive = _Drive();
    var state = await open();
    await subscribe(state);
    await spend(state, '午饭');
    var controller = SyncController(state, transport: (_) => drive);
    await sync(controller);
    final before = state.subscriptions.single;
    final files = {...drive.files};
    controller.dispose();
    await close(state);
    await downgradeToV3();
    final original = await File(path).readAsBytes();

    state = await open();
    expect(await File('$path.v3.bak').readAsBytes(), original);
    expect(state.subscriptions.single.startDate, before.startDate);
    expect(state.subscriptions.single.nextDue, before.nextDue);
    expect((await state.repo.db.query('subscriptions')).single['start_date'], 20260131);
    expect(state.txns.single.note, '午饭');
    controller = SyncController(state, transport: (_) => drive);
    // 升级本身不产生改动，云端文件保持原样。
    await sync(controller);
    expect(drive.files, files);
    controller.dispose();
    await close(state);
  });

  test('账本被没有降级保护的旧程序打开过，装回新版后仍能升级，日期不变', () async {
    var state = await open();
    await subscribe(state);
    await spend(state, '午饭');
    final controller = SyncController(state, transport: (_) => _Drive());
    await sync(controller);
    final before = state.subscriptions.single;
    controller.dispose();
    await close(state);
    // 旧程序只改了版本号，v4 的表和纯日期都还在。
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.setVersion(3);
    await db.close();

    state = await open();
    expect(state.subscriptions.single.startDate, before.startDate);
    expect(state.subscriptions.single.nextDue, before.nextDue);
    expect(state.txns.single.note, '午饭');
    // 基线已不完整，清掉后下次同步重新预览。
    expect(await state.repo.db.query('sync_state'), isEmpty);
    expect(await state.repo.db.query('sync_rows'), isEmpty);
    await close(state);
  });

  test('旧程序不能打开新账本，也不会改动它', () async {
    await close(await open());
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.setVersion(FinnyDatabase.version + 1);
    await db.close();
    final original = await File(path).readAsBytes();
    await expectLater(FinnyDatabase.open(databaseFactoryFfi, path), throwsA(isA<LedgerTooNewException>()));
    expect(await File(path).readAsBytes(), original);
  });

  test('旧格式备份仍可恢复，订阅日期正确换算，新格式拒绝不存在的日期', () async {
    final state = await open();
    await subscribe(state);
    final service = BackupService(state);
    final doc = jsonDecode(utf8.decode(await service.export())) as Map<String, dynamic>;
    expect(doc['format'], 'finny-3');
    doc['subscriptions'].single['next_due'] = 20261340;
    await expectLater(service.preview(utf8.encode(jsonEncode(doc))), throwsFormatException);
    doc['subscriptions'].single['next_due'] = 20261231;
    _oldDates(doc['subscriptions'].single);
    doc['format'] = 'finny-2';
    await service.restore(await service.preview(utf8.encode(jsonEncode(doc))));
    expect(state.subscriptions.single.startDate, DateTime(2026, 1, 31));
    expect(state.subscriptions.single.nextDue, DateTime(2026, 12, 31));
    await close(state);
  });

  test('能合并旧版设备上传的文件，拒绝更新版本的文件', () async {
    final drive = _Drive();
    final phone = await open('${temp.path}/phone.db');
    final desktop = await open('${temp.path}/desktop.db');
    final a = SyncController(phone, transport: (_) => drive);
    final b = SyncController(desktop, transport: (_) => drive);
    await subscribe(phone);
    await sync(a);
    final name = drive.files.keys.single;
    final doc = jsonDecode(drive.files[name]!) as Map<String, dynamic>;
    expect(doc['version'], 2);
    for (final e in (doc['rows'] as Map<String, dynamic>).entries) {
      if (e.key.startsWith('s:')) _oldDates(e.value['d']);
    }
    drive.files[name] = jsonEncode({...doc, 'version': 1});
    await sync(b);
    expect(desktop.subscriptions.single.startDate, DateTime(2026, 1, 31));
    drive.files[name] = jsonEncode({...doc, 'version': 3});
    await expectLater(b.preview(config), throwsA(isA<SyncTransportException>()));
    expect(b.status, contains('请先升级'));
    a.dispose();
    b.dispose();
    await close(phone);
    await close(desktop);
  });

  test('便携目录复制到另一台电脑后换用新的设备号，两边的账都保留', () async {
    final drive = _Drive();
    final original = await open();
    final a = SyncController(original, transport: (_) => drive);
    await spend(original, '午饭');
    await sync(a);
    final copyPath = '${temp.path}/copy.db';
    await File(path).copy(copyPath);
    final vault = await const FlutterSecureStorage().readAll();

    FlutterSecureStorage.setMockInitialValues({});
    final copy = await open(copyPath);
    final b = SyncController(copy, transport: (_) => drive);
    await spend(copy, '副本上的账');
    await sync(b);
    expect(drive.files, hasLength(2));

    FlutterSecureStorage.setMockInitialValues(vault);
    await spend(original, '原电脑的账');
    await sync(a);
    expect(drive.files, hasLength(2));
    expect(original.txns.map((t) => t.note), unorderedEquals(['午饭', '副本上的账', '原电脑的账']));
    a.dispose();
    b.dispose();
    await close(original);
    await close(copy);
  });

  test('基线按条保存，再次同步只改写有变化的行', () async {
    final drive = _Drive();
    final state = await open();
    final c = SyncController(state, transport: (_) => drive);
    await state.repo.db.transaction((txn) async {
      final batch = txn.batch();
      for (var i = 0; i < 3000; i++) {
        batch.insert('transactions', {'amount': 100 + i, 'note': '第 $i 笔', 'category_id': 1,
            'occurred_at': now.millisecondsSinceEpoch, 'created_at': 0});
      }
      await batch.commit(noResult: true);
    });
    await sync(c);
    final db = state.repo.db;
    final sizes = await db.rawQuery('SELECT COUNT(*) AS n, MAX(length(version)) AS m FROM sync_rows');
    expect(sizes.single['n'], greaterThan(3000));
    expect(sizes.single['m'], lessThan(1000));
    expect((await db.query('sync_state')).single['document'].toString().length, lessThan(1000));
    await db.execute('CREATE TABLE touched (key TEXT)');
    await db.execute('CREATE TRIGGER log_rows AFTER INSERT ON sync_rows BEGIN INSERT INTO touched VALUES (NEW.key); END');
    await spend(state, '新的一笔');
    await sync(c);
    expect(await db.query('touched'), hasLength(1));
    c.dispose();
    await close(state);
  });

  test('导入与订阅扣款同日同金额的账单默认不选，每笔扣款只抵一行', () async {
    final state = await open();
    await state.saveSubscription(SubscriptionDraft(name: '会员', icon: '云', color: 1, amountCents: 2600,
        cycleUnit: CycleUnit.month, startDate: now, nextDue: now));
    expect(state.txns.single.origin, EntryOrigin.subscription);
    final preview = await CsvImportService(state).preview(CsvSource.parse(utf8.encode(
        '时间,金额,类型,币种,备注\n2026-12-12 09:30,26,支出,CNY,某视频自动续费\n'
        '2026-12-12 10:30,26,支出,CNY,午餐\n2026-12-13,26,支出,CNY,午餐')));
    expect(preview.entries.map((e) => e.duplicate),
        [CsvDuplicate.subscription, CsvDuplicate.none, CsvDuplicate.none]);
    expect(preview.entries.map((e) => e.selected), [false, true, true]);
    await close(state);
  });
}
