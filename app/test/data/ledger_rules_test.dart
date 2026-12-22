@TestOn('vm')
library;

import 'package:finny/core/period.dart';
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
  late DateTime now;
  late AppState state;

  setUp(() async {
    now = DateTime(2026, 12, 19, 10);
    state = AppState(
      repo: Repository(await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath)),
      settingsStore: MemorySettingsStore(),
      clock: () => now,
    );
    await state.init();
  });

  tearDown(() async {
    state.dispose();
    await state.repo.db.close();
  });

  SubscriptionDraft draft(DateTime start, {bool auto = false}) => SubscriptionDraft(
        name: '会员', icon: '📦', color: 0xFF2F7D5B, amountCents: 1000, cycleUnit: CycleUnit.month,
        startDate: start, nextDue: start, autoRecord: auto,
      );

  TxnDraft txn(int? id, int amount, int category, {DateTime? time}) => TxnDraft(
        id: id, amount: amount, note: '便利店', categoryId: category, time: time ?? now,
        classSource: ClassSource.manual,
      );

  test('改起始日后沿用原来的本期预算，已有设置不被覆盖', () async {
    await state.setBudget(300000);
    await state.updateSettings(state.settings.copyWith(startDay: 25));
    expect(state.currentPeriod.key, '2026-11');
    expect(state.status!.budget, 300000);
    await state.setBudget(180000);
    await state.updateSettings(state.settings.copyWith(startDay: 1));
    await state.updateSettings(state.settings.copyWith(startDay: 25));
    expect(state.status!.budget, 180000);
  });

  test('逾期未处理时改周期，那一期仍待确认', () async {
    now = DateTime(2026, 12, 1);
    await state.saveSubscription(draft(now));
    now = DateTime(2026, 12, 5);
    await state.saveSubscription(
        SubscriptionDraft.fromSubscription(state.subscriptions.single)..cycleEvery = 2);
    expect(state.subscriptions.single.nextDue, DateTime(2026, 12, 1));
    expect(state.pendingCharges, hasLength(1));
  });

  test('本期扣过后挪动扣款日，当月不会再记一笔', () async {
    now = DateTime(2026, 12, 10);
    await state.saveSubscription(draft(now, auto: true));
    now = DateTime(2026, 12, 15);
    await state.saveSubscription(SubscriptionDraft.fromSubscription(state.subscriptions.single)
      ..startDate = DateTime(2026, 12, 20));
    expect(state.subscriptions.single.nextDue, DateTime(2027, 1, 20));
    now = DateTime(2026, 12, 20);
    await state.refreshSubscriptions();
    expect(state.txns, hasLength(1));
  });

  test('只改旧账单金额不改写分类记忆，改分类才重新学习', () async {
    final a = state.categories[0].id, b = state.categories[2].id;
    await state.save(txn(null, 100, a));
    final old = state.txns.single.id;
    await state.save(txn(null, 200, b));
    await state.save(txn(old, 150, a));
    expect(state.learned.single.categoryId, b);
    await state.save(txn(old, 150, state.categories[3].id));
    expect(state.learned.single.categoryId, state.categories[3].id);
  });

  test('撤销删除恢复整行，订阅扣款记录按订阅归集', () async {
    await state.saveSubscription(draft(DateTime(2026, 12, 19), auto: true));
    await state.saveSubscription(draft(DateTime(2026, 12, 19), auto: true));
    final subs = SubscriptionRepository(state.repo.db);
    final charge = (await subs.charges(state.subscriptions.first.id)).single;
    final before = await state.repo.db.query('transactions', orderBy: 'id');
    final row = await state.deleteTxn(charge.id);
    expect(await subs.charges(state.subscriptions.first.id), isEmpty);
    expect(state.txns, hasLength(1));
    await state.restoreTxn(row!);
    expect(await state.repo.db.query('transactions', orderBy: 'id'), before);
  });

  test('往月趋势覆盖整月，不做月底预计', () async {
    final november = Period.containing(DateTime(2026, 11), 1);
    await state.save(txn(null, 500, state.categories.first.id, time: DateTime(2026, 11, 30, 12)));
    final trend = await state.trend(TrendMode.month, month: november);
    expect((trend.start, trend.end), (DateTime(2026, 11), DateTime(2026, 12)));
    expect((trend.spent, trend.projected, trend.title), (500, null, '11月累计支出'));
    expect(trend.history.last.isCurrent, isFalse);
  });
}
