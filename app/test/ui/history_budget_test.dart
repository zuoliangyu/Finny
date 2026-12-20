@TestOn('vm')
library;

import 'dart:convert';

import 'package:finny/app.dart';
import 'package:finny/core/period.dart';
import 'package:finny/core/trend_data.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/services/sync/sync_projection.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/budget/budget_page.dart';
import 'package:finny/ui/home/budget_card.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/trends/trend_charts.dart';
import 'package:finny/ui/trends/trends_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  final now = DateTime(2026, 12, 20);
  late Repository repo;
  late AppState state;

  setUp(() async {
    // 让组件测试的虚拟时钟也能驱动 SQLite 查询。
    repo = Repository(await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath));
    state = AppState(repo: repo, settingsStore: MemorySettingsStore(), clock: () => now);
    await state.init();
  });

  tearDown(() async {
    state.dispose();
    await repo.db.close();
  });

  Period month(int m) => Period.containing(DateTime(2026, m), 1);
  Future<int> setMonth(int m, int cents) => state.setPastBudgets(month(m), month(m), cents, onlyMissing: false);
  Future<void> spend(DateTime time, int cents) async {
    await repo.saveTxn(TxnDraft(
      amount: cents, time: time, note: '餐费', categoryId: state.categories.first.id, classSource: ClassSource.manual,
    ), now: now);
  }

  test('单月覆盖不延续，也不改动同月开始的持续预算', () async {
    await setMonth(5, 8800);
    expect(await repo.budgetFor('2026-06'), isNull);
    expect(state.status!.budget, isNull);
    await repo.setBudget('2026-08', 200000);
    await state.setBudget(400000);
    await setMonth(8, 12345);
    expect(await repo.budgetFor('2026-08'), 12345);
    expect(await repo.budgetFor('2026-09'), 200000);
    expect(await repo.budgetFor('2026-12'), 400000);
    expect((await state.pastPeriods()).last.period, month(5));
  });

  test('批量只补空月，保留零预算、单月设置、沿用值和本期之后的设置', () async {
    await spend(DateTime(2026), 100);
    await repo.setBudget('2026-10', 100000);
    await state.setBudget(400000);
    await repo.setBudget('2027-02', 500000);
    await setMonth(2, 0);
    await setMonth(4, 45600);
    final count = await state.setPastBudgets(month(1), month(11), 300000, onlyMissing: true);
    expect(count, 7);
    expect(await state.setPastBudgets(month(1), month(11), 200000, onlyMissing: true), 0);
    expect((await state.pastPeriods()).reversed.map((m) => m.base), [
      300000, 0, 300000, 45600, 300000, 300000, 300000, 300000, 300000, 100000, 100000,
    ]);
    await setMonth(1, 12345);
    expect(await repo.budgetFor('2026-01'), 12345);
    expect(await repo.budgetFor('2026-02'), 0);
    expect(state.baseBudget, 400000);
    expect(await repo.budgetFor('2027-02'), 500000);
  });

  test('禁止批量覆盖、倒序、无效金额、跨起始日以及写入本期或未来', () async {
    final nov = month(11);
    for (final (from, to, cents, onlyMissing) in [
      (nov.previous, nov, 10, false),
      (nov, nov.previous, 10, true),
      (nov, nov, -1, false),
      (nov, Period.fromKey(nov.key, 10), 10, true),
      (nov, month(12), 10, true),
      (month(13), month(13), 10, false),
    ]) {
      await expectLater(state.setPastBudgets(from, to, cents, onlyMissing: onlyMissing), throwsArgumentError);
    }
    expect(await repo.db.query('budget_changes'), isEmpty);
  });

  test('跨年自定义周期包含空月、首日零点和超过三年的历史', () async {
    await state.updateSettings(const AppSettings(startDay: 10));
    await spend(DateTime(2022, 12, 10), 100);
    await spend(DateTime(2023, 1, 9, 23, 59), 200);
    await spend(DateTime(2023, 1, 10), 400);
    await spend(DateTime(2026, 12, 10), 800);
    final first = Period.fromKey('2022-12', 10);
    expect(await state.setPastBudgets(first, first.next, 500, onlyMissing: true), 2);
    final past = await state.pastPeriods();
    expect(past, hasLength(48));
    expect((await state.periodOptions()).last, first);
    expect(past.last.period.historyLabel, '2022年12月10日–1月9日');
    expect(past.last.spent, 300);
    expect(past.reversed.elementAt(1).spent, 400);
    expect(past.first.spent, 0);
    expect(state.status!.spent, 800);
  });

  test('首页、往月和趋势一致，逐月累加结余，修改往月会重算后续预算', () async {
    await state.updateSettings(const AppSettings(rollover: true));
    await state.setBudget(400000);
    await spend(DateTime(2026, 11, 30), 50000);
    await setMonth(10, 200000);
    await setMonth(11, 100000);
    expect(state.carry, 250000);
    expect(state.status!.budget, 650000);
    final past = (await state.pastPeriods()).first;
    expect(past.base, 100000);
    expect(past.budget, 300000);
    await state.selectPeriod(month(11));
    final trend = await state.trend(TrendMode.month);
    expect(trend.history.map((m) => m.budget), [null, null, null, 200000, 300000, 650000]);
    expect(state.status!.budget, past.budget);
    expect(state.baseBudget, 100000);
    await setMonth(11, 10000);
    expect(state.status!.budget, 210000);
    await state.selectPeriod(month(12));
    expect(state.status!.budget, 560000);
    await setMonth(10, 0);
    expect(state.carry, -40000);
    expect(state.status!.budget, 360000);
  });

  test('图表之前的超支持续扣减，负预算不产生负使用率和虚假的今日超支', () async {
    await repo.setBudget('2026-05', 100000);
    await spend(DateTime(2026, 6, 30), 950000);
    await state.updateSettings(const AppSettings(rollover: true));
    expect(state.baseBudget, 100000);
    expect(state.carry, -250000);
    expect(state.status!.budget, -150000);
    expect(state.status!.usedRatio, isNull);
    expect(state.status!.todayAllowance, 0);
    expect(state.status!.overBudget, isTrue);
    final trend = await state.trend(TrendMode.month);
    expect(trend.history.map((m) => m.budget), [-650000, -550000, -450000, -350000, -250000, -150000]);
    expect(trend.budget, state.status!.budget);
    expect((await state.pastPeriods()).first.budget, -250000);
    await state.updateSettings(const AppSettings(rollover: false));
    expect(state.carry, 0);
    expect(state.status!.budget, 100000);
    expect((await state.pastPeriods()).first.budget, 100000);
    await state.updateSettings(const AppSettings(rollover: true));
    expect(state.status!.budget, -150000);
    await state.deleteTxn((await repo.txnsBetween(DateTime(2026, 6), DateTime(2026, 7))).single.id);
    expect(state.status!.budget, 800000);
  });

  test('未设预算中断顺延，补为零元后结余与超支相抵', () async {
    await state.updateSettings(const AppSettings(rollover: true));
    await state.setBudget(400000);
    await setMonth(10, 100000);
    await spend(DateTime(2026, 11), 150000);
    await state.reload();
    expect(state.carry, 0);
    expect((await state.pastPeriods()).first.budget, isNull);
    await setMonth(11, 0);
    expect(state.carry, -50000);
    expect(state.status!.budget, 350000);
    expect((await state.pastPeriods()).first.budget, 100000);
  });

  test('跨年自定义起始日按周期累计，首日支出归入新周期', () async {
    await repo.setBudget('2025-12', 10000);
    await spend(DateTime(2025, 12, 9), 99999);
    await spend(DateTime(2025, 12, 10), 25000);
    await spend(DateTime(2026, 1, 10), 5000);
    await state.updateSettings(const AppSettings(rollover: true, startDay: 10));
    final history = (await state.pastPeriods()).reversed.toList();
    expect(history[0].period.key, '2025-11');
    expect(history[0].spent, 99999);
    expect(history[0].budget, isNull);
    expect(history[1].spent, 25000);
    expect(history[2].budget, -5000);
    expect(history[3].budget, 0);
    expect(state.status!.budget, 100000);
    expect((await state.trend(TrendMode.month)).budget, 100000);
  });

  test('改为 25 日起后，原上月成为本期，仍能保存本期预算', () async {
    await setMonth(11, 150000);
    await state.updateSettings(const AppSettings(startDay: 25));
    expect(state.currentPeriod.key, '2026-11');
    await state.setBudget(180000);
    expect(state.baseBudget, 180000);
    expect(await repo.budgetFor('2026-12'), 180000);
  });

  test('同步往返时同月的单月覆盖和持续预算独立保留', () async {
    final backup = BackupService(state);
    final original = jsonDecode(utf8.decode(await backup.export()));
    await repo.setBudget('2026-09', 300000);
    await setMonth(9, 12500);
    final records = projectLedger(jsonDecode(utf8.decode(await backup.export())));
    expect(records['b:only:2026-09']!['amount'], 12500);
    expect(records['b:2026-09']!['amount'], 300000);
    final restored = materializeLedger(original, records);
    await backup.preview(utf8.encode(jsonEncode(restored)));
    expect(projectLedger(restored), records);
  });

  testWidgets('切换累计顺延即时显示负余额，趋势图能绘制负预算', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await repo.setBudget('2026-05', 100000);
    await spend(DateTime(2026, 6, 30), 950000);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: BudgetPage(state: state)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    expect(find.text('累计超支 −¥2,500.00，本月可用预算 ¥-1,500.00'), findsOneWidget);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: TrendsPage(state: state)));
    await tester.pumpAndSettle();
    expect(find.text('可用预算 ¥-1,500.00'), findsOneWidget);
    expect(find.byType(HistoryChart), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页切换往月后点预算卡，只回填和保存该月基础预算', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1140, 760);
    addTearDown(tester.view.reset);
    await state.updateSettings(const AppSettings(rollover: true));
    await state.setBudget(400000);
    await setMonth(10, 50000);
    await setMonth(11, 250000);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('2026年12月').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026年11月'));
    await tester.pumpAndSettle();
    expect(state.status!.budget, 300000);
    await tester.tap(find.byType(BudgetCard));
    await tester.pumpAndSettle();
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    expect(tester.widget<TextField>(field).controller!.text, '2500.00');
    await tester.enterText(field, '3500');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.status!.period, month(11));
    expect(state.baseBudget, 350000);
    expect(state.status!.budget, 400000);
    expect(await repo.budgetFor('2026-12'), 400000);
  });

  testWidgets('手机往月可逐月编辑，批量预览并保留已有预算', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);
    await state.setBudget(400000);
    await spend(DateTime(2026, 9), 12345);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: BudgetPage(state: state)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '5555');
    await tester.tap(find.text('2026年11月'));
    await tester.pumpAndSettle();
    final field = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField));
    await tester.enterText(field, '3250.25');
    await tester.tap(find.widgetWithText(FilledButton, '保存').last);
    await tester.pumpAndSettle();
    expect(find.text('5555'), findsOneWidget);
    await tester.tap(find.text('批量设置'));
    await tester.pumpAndSettle();
    expect(find.text('补录 2 个月'), findsOneWidget);
    await tester.tap(find.byType(DropdownButton<int>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026年10月').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('补录 1 个月'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(await repo.budgetFor('2026-09'), isNull);
    expect(await repo.budgetFor('2026-10'), 400000);
    expect(await repo.budgetFor('2026-11'), 325025);
    expect(await repo.budgetFor('2026-12'), 400000);
  });
}
