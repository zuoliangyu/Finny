@TestOn('vm')
library;

import 'dart:async';
import 'dart:convert';

import 'package:finny/app.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/ai/spending_summary.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/home/ledger_composer.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  const config = AiConfig(baseUrl: 'https://relay.invalid', apiKey: 'private-key', model: 'gpt-5');
  const settings = AppSettings(activeAiId: 'legacy', aiProfiles: [config], rollover: true);
  final now = DateTime(2026, 12, 20, 15);
  late AppState state;

  setUp(() async {
    state = AppState(
      repo: Repository(await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath)),
      settingsStore: MemorySettingsStore(settings),
      clock: () => now,
    );
    await state.init();
  });

  tearDown(() async {
    state.dispose();
    await state.repo.db.close();
  });

  Future<void> add(int cents, DateTime date, {bool subscription = false}) async {
    await state.repo.saveTxn(TxnDraft(
      note: '不要外发的备注', amount: cents, time: date, categoryId: state.categories.first.id,
      origin: subscription ? EntryOrigin.subscription : EntryOrigin.manual,
      classSource: ClassSource.manual,
    ), now: now);
  }

  test('本期截至今天，取上期同期、自然周和订阅汇总，顺延与待扣不重复计算', () async {
    await state.repo.setBudget('2026-11', 100000);
    await add(15000, DateTime(2026, 11, 20, 23, 59));
    await add(100000, DateTime(2026, 11, 21));
    await add(3255, DateTime(2026, 12, 7), subscription: true);
    await add(100, DateTime(2026, 12, 13, 23, 59));
    await add(2000, DateTime(2026, 12, 14));
    await add(1500, DateTime(2026, 12, 20));
    await add(9999999, DateTime(2026, 12, 21));
    for (final currency in ['CNY', 'USD']) {
      await state.saveSubscription(SubscriptionDraft(
        name: '不要外发的订阅', note: '不要外发', icon: '云', color: 0xff123456, amountCents: 600,
        currency: currency, startDate: DateTime(2026, 12, 25), nextDue: DateTime(2026, 12, 25),
        cycleUnit: CycleUnit.month, autoRecord: false,
      ));
    }
    final summary = (await spendingSummary(state)).join('\n');
    expect(summary, contains('本期（2026-12-01 至 2026-12-20）共 4 笔，支出 ¥68.55'));
    expect(summary, contains('上期全期（2026-11-01 至 2026-11-30）共 2 笔，支出 ¥1150.00'));
    expect(summary, contains('上期 ¥150.00，减少¥81.45'));
    expect(summary, contains('上周（2026-12-07 至 2026-12-13）共 2 笔，支出 ¥33.55'));
    expect(summary, contains('往期转入 ¥-150.00，可用预算 ¥850.00'));
    expect(summary, contains('已入账订阅 1 笔，合计 ¥32.55'));
    expect(summary, contains('人民币订阅 1 笔，合计 ¥6.00，另有外币 1 笔'));
    expect(summary, contains('预留人民币待扣后余额 ¥775.45'));
    expect(summary, isNot(contains('不要外发')));
    expect(summary, isNot(contains('99999.99')));
  });

  test('自定义周期正确跨年，历史月无预算不冒充零元，不混入本周订阅', () async {
    await state.updateSettings(settings.copyWith(startDay: 10));
    await add(100, DateTime(2026, 1, 9, 23, 59));
    await add(200, DateTime(2026, 1, 10));
    await state.selectPeriod((await state.periodOptions()).last);
    final text = (await spendingSummary(state)).join('\n');
    expect(text, contains('本期（2025-12-10 至 2026-01-09）共 1 笔，支出 ¥1.00'));
    expect(text, contains('本期未设预算'));
    expect(text, contains('各取前 30 天'));
    expect(text, isNot(contains('上周')));
    expect(text, isNot(contains('待扣')));
  });

  test('Messages 不支持时回退 Chat，只发送最近三轮对话和汇总', () async {
    final paths = <String>[];
    final client = AiClassifierClient(
      const AiConfig(baseUrl: 'https://relay.invalid', apiKey: 'private-key', model: 'deepseek-flash'),
      client: MockClient((r) async {
        paths.add(r.url.path);
        final data = jsonDecode(utf8.decode(r.bodyBytes));
        final input = jsonDecode(data['messages'].last['content']);
        expect(input['近期对话'], hasLength(3));
        expect(input['近期对话'].first['问题'], '问题2');
        expect(input['本次问题'], '能省500吗');
        expect(input['本地汇总'], ['本期支出 ¥100.00']);
        if (paths.length == 1) {
          expect(data['system'], contains('只读消费分析'));
          return http.Response('unknown endpoint', 404);
        }
        return http.Response.bytes(utf8.encode('{"choices":[{"message":{"content":"请核对预算"}}]}'), 200);
      }),
    );
    addTearDown(client.close);
    final turns = [for (var i = 1; i <= 4; i++) (question: '问题$i', answer: '回答$i')];
    expect(await client.askAboutSpending('能省500吗', ['本期支出 ¥100.00'], turns), '请核对预算');
    expect(paths, ['/v1/messages', '/v1/chat/completions']);
  });

  testWidgets('手机版上拉对话、查看范围和快捷填入不发请求，金额问题只读且支持追问', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    await add(3288, now);
    await state.reload();
    final before = await state.repo.db.query('transactions');
    final calls = <Map>[];
    final entry = TextEditingController(text: '午饭 35');
    final focus = FocusNode();
    addTearDown(entry.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: Scaffold(
      body: Align(alignment: Alignment.bottomCenter, child: ListenableBuilder(
        listenable: state,
        builder: (_, _) => LedgerComposer(
          state: state, entry: entry, focus: focus, recording: false,
          onRecord: () => fail('AI 问题不允许记账'), onSettings: () {}, onMonth: () {},
          clientFactory: (c) => AiClassifierClient(c, client: MockClient((r) async {
            expect(r.url.path, '/v1/responses');
            final body = utf8.decode(r.bodyBytes);
            expect(body, isNot(contains('不要外发')));
            expect(body, isNot(contains('private-key')));
            expect(body, isNot(contains('午饭 35')));
            final request = jsonDecode(body);
            expect(request['store'], isFalse);
            expect(request['instructions'], contains('只读消费分析'));
            calls.add(jsonDecode(request['input']));
            return http.Response.bytes(utf8.encode('{"output_text":"本期餐饮支出 32.88 元。"}'), 200);
          })),
        ),
      )),
    )));
    await tester.fling(find.byIcon(Icons.keyboard_arrow_up_rounded), const Offset(0, -100), 600);
    await tester.pumpAndSettle();
    await tester.tap(find.text('发送范围'));
    await tester.pumpAndSettle();
    expect(find.textContaining('不附带逐笔账单'), findsOneWidget);
    expect(find.textContaining('不要外发'), findsNothing);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('上周花了多少钱？'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '上周花了多少钱？');
    expect(calls, isEmpty);
    await tester.enterText(find.byType(TextField), '每月省 500 可行吗？');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();
    expect(find.text('本期餐饮支出 32.88 元。'), findsOneWidget);
    expect(calls.single['本次问题'], '每月省 500 可行吗？');
    await tester.fling(find.byTooltip('收起对话'), const Offset(0, 110), 700);
    await tester.pumpAndSettle();
    expect(find.text('发送范围'), findsNothing);
    await tester.tap(find.byIcon(Icons.keyboard_arrow_up_rounded));
    await tester.pumpAndSettle();
    expect(find.text('本期餐饮支出 32.88 元。'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '那餐饮呢？');
    await tester.tap(find.byTooltip('发送问题'));
    await tester.pumpAndSettle();
    expect(calls.last['近期对话'].single['问题'], '每月省 500 可行吗？');
    expect(await state.repo.db.query('transactions'), before);
    await tester.tap(find.text('记账'));
    await tester.pumpAndSettle();
    expect(find.text('午饭 35'), findsOneWidget);
    await tester.tap(find.text('问 AI'));
    await tester.pumpAndSettle();
    await state.selectPeriod(state.currentPeriod.previous);
    await tester.pumpAndSettle();
    expect(find.textContaining('32.88 元'), findsNothing);
    expect(entry.text, '午饭 35');
  });

  testWidgets('失败时保留问题并隐藏服务端原文，切换配置丢弃迟到的回答和历史', (tester) async {
    final gate = Completer<http.Response>();
    final focus = FocusNode();
    final entry = TextEditingController();
    addTearDown(focus.dispose);
    addTearDown(entry.dispose);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: ListenableBuilder(
      listenable: state,
      builder: (_, _) => LedgerComposer(
        state: state, entry: entry, focus: focus, recording: false,
        onRecord: () => fail('不能记账'), onSettings: () {}, onMonth: () {},
        clientFactory: (c) => AiClassifierClient(c, client: MockClient((r) async {
          if (++calls == 1) return http.Response('private-server-error', 401);
          if (calls == 2) return gate.future;
          final input = jsonDecode(jsonDecode(utf8.decode(r.bodyBytes))['input']);
          expect(input['近期对话'], isEmpty);
          return http.Response('{"output_text":"fresh"}', 200);
        })),
      ),
    ))));
    await tester.tap(find.text('问 AI'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '分析这个月');
    await tester.tap(find.byTooltip('发送问题'));
    await tester.pumpAndSettle();
    expect(find.textContaining('HTTP 401'), findsOneWidget);
    expect(find.textContaining('private-server-error'), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '分析这个月');
    await tester.tap(find.byTooltip('发送问题'));
    await tester.pump();
    expect(calls, 2);
    const second = AiConfig(id: 'new', baseUrl: 'https://new.invalid', apiKey: 'new-key', model: 'gpt-5');
    await state.updateSettings(const AppSettings(activeAiId: 'new', aiProfiles: [second]));
    await tester.pump();
    gate.complete(http.Response('{"output_text":"outdated"}', 200));
    await tester.pumpAndSettle();
    expect(find.text('outdated'), findsNothing);
    await tester.enterText(find.byType(TextField), '这期呢');
    await tester.tap(find.byTooltip('发送问题'));
    await tester.pumpAndSettle();
    expect(find.text('fresh'), findsOneWidget);
    await tester.tap(find.byTooltip('清空对话'));
    await tester.pumpAndSettle();
    expect(find.text('fresh'), findsNothing);
  });

  testWidgets('首页记账草稿跨桌面与窄屏保留，未配置 AI 时可跳转设置', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 800);
    addTearDown(tester.view.reset);
    await state.updateSettings(const AppSettings());
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '地铁 6');
    await tester.tap(find.text('问 AI'));
    await tester.pumpAndSettle();
    expect(find.text('前往设置'), findsOneWidget);
    tester.view.physicalSize = const Size(360, 680);
    await tester.pumpAndSettle();
    await tester.tap(find.text('前往设置'));
    await tester.pumpAndSettle();
    expect(find.text('AI 配置'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('记账'));
    await tester.pumpAndSettle();
    expect(find.text('地铁 6'), findsOneWidget);
  });
}
