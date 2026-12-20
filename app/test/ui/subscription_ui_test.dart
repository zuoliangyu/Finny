@TestOn('vm')
library;

import 'dart:io' show Platform;

import 'package:finny/app.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/subscriptions/subscription_deck.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final today = DateTime(2026, 12, 20);
  late AppState state;

  setUp(() async {
    final db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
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

  testWidgets('桌面首页已扣款订阅并排显示两张竖卡，点击可编辑，明细不变', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1140, 760);
    addTearDown(tester.view.reset);
    for (final sub in state.subscriptions.toList()) {
      if (sub.currency == 'CNY') {
        await tester.runAsync(() => state.settleSubscription(sub));
      } else {
        await tester.runAsync(() => state.saveSubscription(
            SubscriptionDraft.fromSubscription(sub)..status = SubStatus.paused));
      }
    }
    expect(state.pendingCharges, isEmpty);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    final deck = find.byType(SubscriptionDeck);
    Finder card(Subscription sub) => find.byKey(ValueKey('home-sub-${sub.id}'));
    final active = state.subscriptions.where((s) => s.isActive).toList();
    final first = card(active[0]);
    final second = card(active[1]);
    final rect = tester.getRect(first);
    final neighbor = tester.getRect(second);
    expect(tester.getTopLeft(deck).dy, greaterThan(tester.getBottomLeft(find.byType(TextField)).dy));
    expect(rect.height, greaterThan(rect.width));
    expect(neighbor.top, rect.top);
    expect(neighbor.left, greaterThan(rect.right));
    expect(neighbor.size, rect.size);
    expect(find.byTooltip('下一页'), findsNothing);
    expect(find.text('音乐'), findsNWidgets(2));
    expect(find.text('视频'), findsNWidgets(2));
    expect(find.text('云盘'), findsNothing);
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(find.text('编辑订阅'), findsOneWidget);
    expect(find.widgetWithText(TextField, active[1].name), findsOneWidget);
    Navigator.pop(tester.element(find.byType(Dialog)));
    await tester.pumpAndSettle();
    expect(state.txns, hasLength(2));
    expect(state.status!.spent, 6800);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows);

  testWidgets('桌面三项订阅按双列翻页，单独的末张不拉宽', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 960);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    final deck = find.byType(SubscriptionDeck);
    Finder label(String text) => find.descendant(of: deck, matching: find.text(text));
    final width = tester.getSize(find.byKey(ValueKey('home-sub-${state.subscriptions.first.id}'))).width;
    expect(label('1 / 2'), findsOneWidget);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(label('2 / 2'), findsOneWidget);
    expect(label('云盘'), findsOneWidget);
    expect(tester.getSize(find.byKey(ValueKey('home-sub-${state.subscriptions.last.id}'))).width, width);
    await tester.drag(label('云盘'), const Offset(260, 0), kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(label('1 / 2'), findsOneWidget);
    expect(label('音乐'), findsOneWidget);
    expect(label('视频'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !Platform.isWindows);

  testWidgets('Windows 订阅页共用预算，支持筛选、日历与窄窗切换', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1120, 720);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅管理'));
    await tester.pumpAndSettle();
    expect(find.text('扣款日历'), findsOneWidget);
    expect(find.text('¥68.00'), findsOneWidget);
    expect(find.text('¥432.00'), findsOneWidget);
    final music = state.subscriptions.firstWhere((s) => s.name == '音乐');
    await tester.runAsync(() => state.settleSubscription(music));
    await tester.pumpAndSettle();
    expect(find.text('1 笔已记入账本'), findsOneWidget);
    expect(find.text('¥432.00'), findsOneWidget);
    await tester.tap(find.text('20'));
    await tester.pumpAndSettle();
    expect(find.text('查看全部'), findsOneWidget);
    await tester.tap(find.text('待确认'));
    await tester.pumpAndSettle();
    expect(find.text('已扣款'), findsNWidgets(2));
    await tester.enterText(find.byType(TextField), '云盘');
    await tester.pumpAndSettle();
    expect(find.text('已扣款'), findsOneWidget);
    await tester.tap(find.text('添加订阅'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    Navigator.pop(tester.element(find.byType(Dialog)));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(900, 610);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(480, 680);
    await tester.pumpAndSettle();
    expect(find.text('扣款日历'), findsNothing);
    expect(find.text('本期待扣 · 2 笔'), findsOneWidget);
  }, skip: !Platform.isWindows);

  testWidgets('扣款后从预留转入已花，外币不混入人民币', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    expect(find.textContaining('待扣 2 笔 ¥68.00'), findsOneWidget);
    expect(find.textContaining('预留后可用 ¥432.00'), findsOneWidget);
    final music = state.subscriptions.firstWhere((s) => s.name == '音乐');
    await tester.runAsync(() => state.settleSubscription(music));
    await tester.pumpAndSettle();
    expect(find.textContaining('待扣 1 笔 ¥48.00'), findsOneWidget);
    expect(find.textContaining('预留后可用 ¥432.00'), findsOneWidget);
    expect(find.textContaining('外币 1 笔待确认'), findsOneWidget);
    await tester.tap(find.textContaining('待扣 1 笔'));
    await tester.pumpAndSettle();
    expect(find.text('订阅管理'), findsOneWidget);
    expect(find.text('本期待扣 · 2 笔'), findsOneWidget);
    await tester.tap(find.text('添加订阅'));
    await tester.pumpAndSettle();
    expect(find.text('支出分类'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('外币扣款要填写有效的人民币金额，取消不入账', (tester) async {
    state.subscriptions = state.subscriptions.where((s) => s.currency == 'USD').toList();
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('外币 1 笔待确认'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('已扣款'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已扣款'));
    await tester.pumpAndSettle();
    final confirm = find.widgetWithText(FilledButton, '确认入账');
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
    await tester.enterText(find.byType(TextField).last, '73.25');
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(state.txns, isEmpty);
  });
}
