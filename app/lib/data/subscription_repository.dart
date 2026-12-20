import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'subscription_model.dart';

/// 订阅相关的数据库读写。
class SubscriptionRepository {
  SubscriptionRepository(this.db);

  final Database db;

  // ---------- 读 ----------

  Future<List<Subscription>> all({bool activeOnly = false}) async {
    final rows = await db.query(
      'subscriptions',
      where: activeOnly ? "status = 'active'" : null,
      orderBy: 'next_due ASC',
    );
    return rows.map(Subscription.fromRow).toList();
  }

  Future<Subscription?> byId(int id) async {
    final rows = await db.query('subscriptions', where: 'id = ?', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : Subscription.fromRow(rows.first);
  }

  /// 本月将扣的订阅总金额（仅 CNY，active）。
  Future<int> monthlyTotalCny(DateTime month) async {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 1);
    final rows = await db.query(
      'subscriptions',
      where: "status = 'active' AND currency = 'CNY' AND next_due >= ? AND next_due < ?",
      whereArgs: [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return rows.fold<int>(0, (s, r) => s + (r['amount_cents'] as int));
  }

  // ---------- 写 ----------

  Future<int> add(SubscriptionDraft d, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return db.insert('subscriptions', {
      'name': d.name.trim(),
      'icon': d.icon.trim(),
      'color': d.color,
      'amount_cents': d.amountCents,
      'currency': d.currency,
      'cycle_unit': d.cycleUnit.name,
      'cycle_every': d.cycleEvery,
      'start_date': d.startDate.millisecondsSinceEpoch,
      'next_due': d.nextDue.millisecondsSinceEpoch,
      'category_id': d.categoryId,
      'note': d.note.trim(),
      'status': d.status.name,
      'auto_record': d.autoRecord ? 1 : 0,
      'created_at': ts,
    });
  }

  Future<void> update(int id, SubscriptionDraft d) async {
    await db.update(
      'subscriptions',
      {
        'name': d.name.trim(),
        'icon': d.icon.trim(),
        'color': d.color,
        'amount_cents': d.amountCents,
        'currency': d.currency,
        'cycle_unit': d.cycleUnit.name,
        'cycle_every': d.cycleEvery,
        'start_date': d.startDate.millisecondsSinceEpoch,
        'next_due': d.nextDue.millisecondsSinceEpoch,
        'category_id': d.categoryId,
        'note': d.note.trim(),
        'status': d.status.name,
        'auto_record': d.autoRecord ? 1 : 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> delete(int id) async {
    await db.delete('subscriptions', where: 'id = ?', whereArgs: [id]);
  }

  /// 推进 nextDue 到下一个周期。由 AppState 在记账后调用。
  Future<void> advanceDue(int id, DateTime current, CycleUnit unit, int every) async {
    final next = _addCycle(current, unit, every);
    await db.update(
      'subscriptions',
      {'next_due': next.millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 把 status 改成 paused / active。
  Future<void> setStatus(int id, SubStatus status) async {
    await db.update(
      'subscriptions',
      {'status': status.name},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  // ---------- 检查过期需要自动记账 ----------

  /// 返回所有 active、autoRecord=1、nextDue <= today 的订阅。
  Future<List<Subscription>> dueForAutoRecord(DateTime today) async {
    final ts = DateTime(today.year, today.month, today.day + 1).millisecondsSinceEpoch;
    final rows = await db.query(
      'subscriptions',
      where: "status = 'active' AND auto_record = 1 AND next_due < ?",
      whereArgs: [ts],
      orderBy: 'next_due ASC',
    );
    return rows.map(Subscription.fromRow).toList();
  }
}

DateTime _addCycle(DateTime d, CycleUnit unit, int every) {
  return switch (unit) {
    CycleUnit.day => d.add(Duration(days: every)),
    CycleUnit.week => d.add(Duration(days: every * 7)),
    CycleUnit.month => _addMonths(d, every),
    CycleUnit.year => _addMonths(d, every * 12),
  };
}

DateTime _addMonths(DateTime d, int months) {
  final totalMonths = d.month - 1 + months;
  final year = d.year + totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, d.day.clamp(1, lastDay));
}

class SubscriptionDraft {
  SubscriptionDraft({
    this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.amountCents,
    this.currency = 'CNY',
    required this.cycleUnit,
    this.cycleEvery = 1,
    required this.startDate,
    required this.nextDue,
    this.categoryId,
    this.note = '',
    this.status = SubStatus.active,
    this.autoRecord = true,
  });

  final int? id;
  String name;
  String icon;
  int color;
  int amountCents;
  String currency;
  CycleUnit cycleUnit;
  int cycleEvery;
  DateTime startDate;
  DateTime nextDue;
  int? categoryId;
  String note;
  SubStatus status;
  bool autoRecord;

  factory SubscriptionDraft.fromSubscription(Subscription s) => SubscriptionDraft(
        id: s.id,
        name: s.name,
        icon: s.icon,
        color: s.color,
        amountCents: s.amountCents,
        currency: s.currency,
        cycleUnit: s.cycleUnit,
        cycleEvery: s.cycleEvery,
        startDate: s.startDate,
        nextDue: s.nextDue,
        categoryId: s.categoryId,
        note: s.note,
        status: s.status,
        autoRecord: s.autoRecord,
      );
}
