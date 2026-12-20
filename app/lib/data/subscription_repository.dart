import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/subscription_model.dart';

/// 订阅相关的数据库读写。
class SubscriptionRepository {
  SubscriptionRepository(this.db);

  final Database db;

  Future<List<Subscription>> all({bool activeOnly = false}) async {
    final rows = await db.query(
      'subscriptions',
      where: activeOnly ? "status = 'active'" : null,
      orderBy: 'next_due ASC',
    );
    return rows.map(Subscription.fromRow).toList();
  }

  Future<Subscription?> byId(int id, {DatabaseExecutor? executor}) async {
    final rows = await (executor ?? db).query(
      'subscriptions', where: 'id = ?', whereArgs: [id], limit: 1,
    );
    return rows.isEmpty ? null : Subscription.fromRow(rows.first);
  }

  Map<String, Object?> _values(SubscriptionDraft d, DateTime due) {
    if (d.cycleEvery < 1) throw ArgumentError('周期必须为正数');
    return {
      'name': d.name.trim(),
      'icon': d.icon.trim(),
      'color': d.color,
      'amount_cents': d.amountCents,
      'currency': d.currency,
      'cycle_unit': d.cycleUnit.name,
      'cycle_every': d.cycleEvery,
      'start_date': dateOnly(d.startDate).millisecondsSinceEpoch,
      'next_due': due.millisecondsSinceEpoch,
      'category_id': d.categoryId,
      'note': d.note.trim(),
      'status': d.status.name,
      'auto_record': d.autoRecord && d.currency == 'CNY' ? 1 : 0,
    };
  }

  Future<int> add(SubscriptionDraft d, {DateTime? now}) async {
    final due = nextDueAfter(d.startDate, d.cycleUnit, d.cycleEvery, d.nextDue);
    return db.insert('subscriptions', {
      ..._values(d, due),
      'created_at': (now ?? DateTime.now()).millisecondsSinceEpoch,
    });
  }

  Future<void> update(int id, SubscriptionDraft d, {DateTime? now}) async {
    await db.transaction((txn) async {
      final old = await byId(id, executor: txn);
      if (old == null) return;
      final today = dateOnly(now ?? DateTime.now());
      // 编辑名称、金额等不重置进度。恢复时直接略过暂停期间的期次。
      var due = old.nextDue;
      if (old.startDate != dateOnly(d.startDate) ||
          old.cycleUnit != d.cycleUnit || old.cycleEvery != d.cycleEvery) {
        final todayHandled = old.nextDue.isAfter(today) &&
            nextDueAfter(old.startDate, old.cycleUnit, old.cycleEvery, today) == today;
        due = nextDueAfter(d.startDate, d.cycleUnit, d.cycleEvery,
            todayHandled ? DateTime(today.year, today.month, today.day + 1) : today);
      } else if (!old.isActive && d.status == SubStatus.active && due.isBefore(today)) {
        due = nextDueAfter(d.startDate, d.cycleUnit, d.cycleEvery, today);
      }
      await txn.update('subscriptions', _values(d, due), where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<void> delete(int id) async {
    await db.delete('subscriptions', where: 'id = ?', whereArgs: [id]);
  }

  /// 事务内复核期次，再写账并推进进度，重复点击和并发刷新只会处理一次。
  Future<void> settle(
    Subscription expected, {
    required DateTime now,
    required int fallbackId,
    bool automatic = false,
    bool skip = false,
    int? paidCents,
  }) async {
    await db.transaction((txn) async {
      final s = await byId(expected.id, executor: txn);
      if (s == null || !s.isActive || s.nextDue != expected.nextDue ||
          s.daysUntilDue(now) > 0) {
        return;
      }
      if (automatic && (!s.autoRecord || s.hasBacklog(now))) return;
      final source = (await txn.query('subscriptions', columns: ['sync_id'],
          where: 'id = ?', whereArgs: [s.id])).single;
      final day = s.nextDue.toIso8601String().split('T').first;
      final chargeId = 'charge:${source['sync_id']}:$day';
      if (skip) {
        await txn.insert('skipped_charges', {'sync_id': chargeId},
            conflictAlgorithm: ConflictAlgorithm.ignore);
      } else {
        final amount = paidCents ?? (s.currency == 'CNY' ? s.amountCents : null);
        if (amount == null || amount <= 0) throw ArgumentError('请填写实付人民币金额');
        final existing = await txn.query('transactions', columns: ['id'],
            where: 'sync_id = ?', whereArgs: [chargeId]);
        if (existing.isEmpty) {
          await txn.insert('transactions', {
            'sync_id': chargeId,
            'amount': amount,
            'note': s.name,
            'category_id': s.categoryId ?? fallbackId,
            'occurred_at': s.nextDue.millisecondsSinceEpoch,
            'created_at': now.millisecondsSinceEpoch,
            'origin': EntryOrigin.subscription.name,
            'class_source': ClassSource.rule.name,
          });
        }
      }
      await txn.update('subscriptions',
          {'next_due': s.followingDue.millisecondsSinceEpoch},
          where: 'id = ?', whereArgs: [s.id]);
    });
  }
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
