@TestOn('vm')
library;

import 'dart:io' show Platform;

import 'package:finny/app.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/subscriptions/subscription_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final today = DateTime(2026, 12, 20);
  late AppState state;

  setUp(() async {
    final db = await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    state = AppState(
      repo: Repository(db),
      settingsStore: MemorySettingsStore(),
      clock: () => today,
    );
    await state.init();
    await state.setBudget(50000);
    for (final (name, amount, currency) in [('音乐', 2000, 'CNY'), ('视频', 4800, 'CNY'), ('云盘', 1000, 'USD')]) {
      await state.saveSubscription(SubscriptionDraft(
        name: name,
        icon: '🎵',
        color: 0xFF2F7D5B,
        amountCents: amount,
        currency: currency,
        cycleUnit: CycleUnit.month,
        startDate: today,
        nextDue: today,
        autoRecord: false,
      ));
    }
  });

  tearDown(() async {
    state.dispose();
    await state.repo.db.close();
  });

  Subscription named(String name) => state.subscriptions.firstWhere((s) => s.name == name);

  void resize(WidgetTester tester, Size size) {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
  }

  Future<void> openList(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: SubscriptionListPage(state: state)));
    await tester.pumpAndSettle();
  }

  testWidgets('宽屏显示列表和日历，窄屏只留同一份列表', (tester) async {
    resize(tester, const Size(1120, 760));
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅'));
    await tester.pumpAndSettle();
    expect(find.text('扣款日历'), findsOneWidget);
    expect(find.text('待确认 3'), findsOneWidget);
    expect(find.text('¥68.00'), findsNWidgets(2));
    expect(find.text('¥432.00'), findsOneWidget);
    await state.settleSubscription(named('音乐'));
    await tester.pumpAndSettle();
    expect(find.text('1 笔已入账'), findsOneWidget);
    expect(find.text('¥432.00'), findsOneWidget);
    expect(find.text('待确认 2'), findsOneWidget);
    expect(find.text('订阅中 1'), findsOneWidget);
    await tester.tap(find.text('21'));
    await tester.pumpAndSettle();
    expect(find.text('12月21日没有扣款'), findsOneWidget);
    for (final size in const [Size(900, 610), Size(480, 680), Size(320, 640)]) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(find.text('扣款日历'), findsNothing);
    expect(find.text('待确认 2'), findsOneWidget);
  }, skip: !Platform.isWindows);

  testWidgets('扣款后从预留转入已花，外币不混入人民币', (tester) async {
    resize(tester, const Size(360, 800));
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    expect(find.textContaining('待扣 2 笔 ¥68.00'), findsOneWidget);
    expect(find.textContaining('预留后可用 ¥432.00'), findsOneWidget);
    await state.settleSubscription(named('音乐'));
    await tester.pumpAndSettle();
    expect(find.textContaining('待扣 1 笔 ¥48.00'), findsOneWidget);
    expect(find.textContaining('预留后可用 ¥432.00'), findsOneWidget);
    expect(find.textContaining('外币 1 笔待确认'), findsOneWidget);
    await tester.tap(find.textContaining('待扣 1 笔'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加订阅'));
    await tester.pumpAndSettle();
    expect(find.text('支出分类'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('外币扣款要填写有效的人民币金额，取消不入账', (tester) async {
    state.subscriptions = [named('云盘')];
    await openList(tester);
    await tester.tap(find.text('已扣款'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, '确认入账');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField), '73.25');
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(state.txns, isEmpty);
  });

  testWidgets('人民币扣款可改实付金额，订阅里能看到扣款记录', (tester) async {
    state.subscriptions = [named('音乐')];
    await openList(tester);
    await tester.tap(find.text('已扣款'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, '20.00'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '15');
    await tester.pump();
    await tester.tap(find.text('确认入账'));
    await tester.pumpAndSettle();
    expect(state.txns.single.amount, 1500);
    expect(named('音乐').amountCents, 2000);
    await tester.tap(find.text('音乐'));
    await tester.pumpAndSettle();
    expect(find.text('已付 1 笔 · ¥15.00'), findsOneWidget);
  });

  testWidgets('停用后收进折叠分组，不再计入折算', (tester) async {
    resize(tester, const Size(480, 1000));
    await openList(tester);
    expect(state.recurringCost, (monthly: 6800, yearly: 81600, foreignCount: 1));
    await tester.tap(find.text('视频'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('停用'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(named('视频').status, SubStatus.cancelled);
    expect(state.recurringCost.monthly, 2000);
    expect(find.text('视频'), findsNothing);
    await tester.tap(find.text('展开'));
    await tester.pumpAndSettle();
    expect(find.text('视频'), findsOneWidget);
    expect(find.text('已停用'), findsOneWidget);
  });

  testWidgets('新增订阅会立刻入账时写在按钮上，校验提示显示在面板内', (tester) async {
    resize(tester, const Size(480, 1000));
    await openList(tester);
    await tester.tap(find.text('添加订阅'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '保存'));
    await tester.pumpAndSettle();
    expect(find.text('请填写名称'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '名称'), '网盘');
    await tester.enterText(find.widgetWithText(TextField, '金额'), '12');
    await tester.pumpAndSettle();
    expect(find.text('下次扣款 2026年12月20日'), findsOneWidget);
    // 点面板外时先确认，填写的内容不会直接丢失。
    await tester.tapAt(const Offset(240, 10));
    await tester.pumpAndSettle();
    expect(find.text('放弃修改？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存并入账 ¥12.00'));
    await tester.pumpAndSettle();
    expect(state.txns.single.amount, 1200);
    expect(find.text('已记入「网盘」¥12.00'), findsOneWidget);
  });

  test('年付折算到每月，长周期提前 30 天提醒', () async {
    Future<Subscription> add(CycleUnit unit, DateTime due) async {
      final name = '${unit.name}${dayKey(due)}';
      await state.saveSubscription(SubscriptionDraft(name: name, icon: '🌐', color: 0, amountCents: 12000,
          cycleUnit: unit, startDate: due, nextDue: due, autoRecord: false));
      return named(name);
    }
    final yearly = await add(CycleUnit.year, DateTime(2027, 1, 15));
    expect(yearly.monthlyCents, 1000);
    expect(yearly.isSoon(today), isTrue);
    expect((await add(CycleUnit.month, DateTime(2027, 1, 15))).isSoon(today), isFalse);
  });
}
