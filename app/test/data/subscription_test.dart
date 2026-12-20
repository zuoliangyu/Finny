@TestOn('vm')
library;

import 'package:finny/core/trend_data.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  late Database db;
  late DateTime now;
  late AppState state;

  setUp(() async {
    now = DateTime(2026, 1, 31, 12);
    db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
    state = AppState(
      repo: Repository(db),
      settingsStore: MemorySettingsStore(),
      clock: () => now,
    );
    await state.init();
  });

  tearDown(() => db.close());

  SubscriptionDraft draft(DateTime start) => SubscriptionDraft(
    name: '视频会员',
    icon: '📦',
    color: 0,
    amountCents: 1800,
    cycleUnit: CycleUnit.month,
    startDate: start,
    nextDue: start,
  );

  test('月末和闰日按首次扣款日推算，拒绝零周期', () {
    expect(nextDueAfter(now, CycleUnit.month, 1, DateTime(2026, 3)), DateTime(2026, 3, 31));
    expect(nextDueAfter(DateTime(2024, 2, 29), CycleUnit.year, 1, DateTime(2028)), DateTime(2028, 2, 29));
    expect(() => nextDueAfter(now, CycleUnit.day, 0, DateTime(2027)), throwsArgumentError);
  });

  test('启动和恢复前台时自动入账，同日编辑和并发刷新不重复', () async {
    await SubscriptionRepository(db).add(draft(now));
    await state.init();
    expect(state.txns.single.origin, EntryOrigin.subscription);
    expect(state.subscriptions.single.nextDue, DateTime(2026, 2, 28));
    final edited = SubscriptionDraft.fromSubscription(state.subscriptions.single)
      ..nextDue = now
      ..amountCents = 2200;
    await state.saveSubscription(edited);
    expect(state.txns.single.amount, 1800);
    now = DateTime(2026, 2, 28);
    await Future.wait([state.refreshSubscriptions(), state.refreshSubscriptions()]);
    expect(state.txns.single.amount, 2200);
    expect(state.subscriptions.single.nextDue, DateTime(2026, 3, 31));
  });

  test('积压逐期跳过或确认，重复确认只生成一笔账', () async {
    await state.saveSubscription(draft(DateTime(2025, 12, 31)));
    final first = state.subscriptions.single;
    expect(first.hasBacklog(now), isTrue);
    await state.settleSubscription(first, skip: true);
    expect(state.txns, isEmpty);
    final second = state.subscriptions.single;
    await Future.wait([state.settleSubscription(second), state.settleSubscription(second)]);
    expect(state.txns.single.amount, 1800);
    expect(state.subscriptions.single.nextDue, DateTime(2026, 2, 28));
    expect(await state.repo.totalBetween(DateTime(2025, 12), DateTime(2026)), 0);
  });

  test('暂停期间不计预留，恢复后直接跳过暂停期', () async {
    await state.saveSubscription(draft(now)..status = SubStatus.paused);
    expect(state.pendingCharges, isEmpty);
    now = DateTime(2026, 4, 2);
    await state.saveSubscription(SubscriptionDraft.fromSubscription(state.subscriptions.single)
      ..status = SubStatus.active);
    expect(state.subscriptions.single.nextDue, DateTime(2026, 4, 30));
    expect(await db.query('transactions'), isEmpty);
  });

  test('删除分类后订阅改用其他，推进失败不会留下半笔账', () async {
    final category = state.categories.firstWhere((c) => !c.isFallback);
    await state.saveSubscription(draft(now)
      ..categoryId = category.id
      ..autoRecord = false);
    await state.deleteCategory(category.id);
    final current = state.subscriptions.single;
    expect(current.categoryId, isNull);
    await db.execute('''CREATE TRIGGER fail_advance BEFORE UPDATE ON subscriptions
      BEGIN SELECT RAISE(ABORT, 'advance failed'); END''');
    await expectLater(state.settleSubscription(current), throwsA(isA<DatabaseException>()));
    expect(await db.query('transactions'), isEmpty);
    await db.execute('DROP TRIGGER fail_advance');
    await state.settleSubscription(current);
    expect(state.categoryById(state.txns.single.categoryId).isFallback, isTrue);
    await state.init();
    expect(state.subscriptions.single.nextDue, DateTime(2026, 2, 28));
    expect(state.txns.single.amount, 1800);
  });

  test('分类趋势和明细使用同一个截至今天的开区间', () async {
    now = DateTime(2026, 1, 20);
    for (final day in [20, 21]) {
      await state.repo.saveTxn(TxnDraft(
        amount: 100,
        note: '午饭',
        categoryId: state.categories.first.id,
        time: DateTime(2026, 1, day, 12),
        classSource: ClassSource.manual,
      ));
    }
    for (final mode in TrendMode.values) {
      final trend = await state.trend(mode);
      expect(trend.end, DateTime(2026, 1, 21));
      expect(trend.categoryChanges.single.current, 100);
      expect(await state.repo.totalBetween(trend.start, trend.end), trend.spent);
    }
  });

  test('自定义预算周期统计全部期次，外币只按实付人民币记账', () async {
    await state.updateSettings(const AppSettings(startDay: 25));
    await state.saveSubscription(draft(DateTime(2026, 1, 18))
      ..cycleUnit = CycleUnit.week
      ..autoRecord = false);
    await state.saveSubscription(draft(now)..currency = 'USD');
    final usd = state.subscriptions.singleWhere((s) => s.currency == 'USD');
    expect(usd.autoRecord, isFalse);
    expect(state.status!.spent, 0);
    expect(state.subscriptionSummary, (cents: 9000, count: 5, foreignCount: 1));
    expect(state.pendingCharges.first.due, DateTime(2026, 1, 25));
    expect(state.pendingCharges.last.due, DateTime(2026, 2, 22));
    await expectLater(state.settleSubscription(usd), throwsArgumentError);
    await state.settleSubscription(usd, paidCents: 12500);
    expect(state.status!.spent, 12500);
    expect(state.subscriptionSummary.foreignCount, 0);
  });
}
