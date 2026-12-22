import 'package:finny/core/period.dart';

/// 订阅周期单位。
enum CycleUnit {
  day,
  week,
  month,
  year;

  String get label => switch (this) {
        CycleUnit.day => '天',
        CycleUnit.week => '周',
        CycleUnit.month => '月',
        CycleUnit.year => '年',
      };

  static CycleUnit parse(String s) =>
      CycleUnit.values.firstWhere((e) => e.name == s, orElse: () => CycleUnit.month);
}

enum SubStatus {
  active,
  paused,
  cancelled;

  static SubStatus parse(String? s) =>
      SubStatus.values.firstWhere((e) => e.name == s, orElse: () => SubStatus.active);
}

class Subscription {
  const Subscription({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.amountCents,
    required this.currency,
    required this.cycleUnit,
    required this.cycleEvery,
    required this.startDate,
    required this.nextDue,
    required this.categoryId,
    required this.note,
    required this.status,
    required this.autoRecord,
    required this.createdAt,
  });

  final int id;
  final String name;

  /// 一个 emoji 或图片 URL。
  final String icon;
  final int color;

  /// 每个周期扣款金额，单位分。
  final int amountCents;

  /// 'CNY' | 'USD' | 'EUR' 等。
  final String currency;

  final CycleUnit cycleUnit;

  /// 周期倍数：cycleEvery=3 + cycleUnit=month → 季付。
  final int cycleEvery;

  final DateTime startDate;
  final DateTime nextDue;
  final int? categoryId;
  final String note;
  final SubStatus status;

  /// 到期后自动生成一笔记账记录并推进 nextDue。
  final bool autoRecord;
  final DateTime createdAt;

  /// 距今天还有几天到期（负数为已过期）。
  int daysUntilDue(DateTime today) => daysBetween(today, nextDue);

  bool get isActive => status == SubStatus.active;

  /// 折算到每月的金额，单位分。
  double get monthlyCents => amountCents / cycleEvery * switch (cycleUnit) {
        CycleUnit.day => 365 / 12,
        CycleUnit.week => 365 / 84,
        CycleUnit.month => 1,
        CycleUnit.year => 1 / 12,
      };

  /// 三天内到期。半年以上的长周期金额较大，提前 30 天提醒。
  bool isSoon(DateTime today) {
    final days = daysUntilDue(today);
    final long = daysBetween(nextDue, followingDue) >= 180;
    return isActive && days >= 0 && days <= (long ? 30 : 3);
  }

  /// 每次都以首次扣款日为基准，避免二月末将后续扣款日永久提前。
  DateTime get followingDue => nextDueAfter(
        startDate, cycleUnit, cycleEvery,
        DateTime(nextDue.year, nextDue.month, nextDue.day + 1),
      );

  bool hasBacklog(DateTime today) =>
      isActive && !followingDue.isAfter(dateOnly(today));

  /// 只展开预算周期内尚未处理的期次，跳过更早的积压。
  Iterable<DateTime> pendingIn(Period period) sync* {
    if (!isActive) return;
    final from = period.start.isAfter(nextDue) ? period.start : nextDue;
    var due = nextDueAfter(startDate, cycleUnit, cycleEvery, from);
    while (due.isBefore(period.end)) {
      yield due;
      due = nextDueAfter(startDate, cycleUnit, cycleEvery,
          DateTime(due.year, due.month, due.day + 1));
    }
  }

  String get cycleLabel {
    if (cycleEvery == 1) return '每${cycleUnit.label}';
    if (cycleUnit == CycleUnit.month && cycleEvery == 3) return '每季度';
    if (cycleUnit == CycleUnit.month && cycleEvery == 6) return '每半年';
    return '每 $cycleEvery ${cycleUnit.label}';
  }

  factory Subscription.fromRow(Map<String, Object?> row) {
    final every = row['cycle_every'] as int? ?? 1;
    final unit = CycleUnit.parse(row['cycle_unit'] as String? ?? 'month');
    final currency = row['currency'] as String? ?? 'CNY';
    final start = parseDayKey(row['start_date'] as int);
    final due = parseDayKey(row['next_due'] as int);
    if (start == null || due == null) throw const FormatException('订阅日期无效');
    // 旧表允许零周期，保留条目供手动修正，禁止自动扣款。
    final interval = every > 0 ? every : 1;
    return Subscription(
        id: row['id'] as int,
        name: row['name'] as String,
        icon: row['icon'] as String? ?? '📦',
        color: row['color'] as int? ?? 0xFF2F7D5B,
        amountCents: row['amount_cents'] as int,
        currency: currency,
        cycleUnit: unit,
        cycleEvery: interval,
        startDate: dateOnly(start),
        nextDue: nextDueAfter(start, unit, interval, due),
        categoryId: row['category_id'] as int?,
        note: row['note'] as String? ?? '',
        status: SubStatus.parse(row['status'] as String?),
        autoRecord: currency == 'CNY' && every > 0 &&
            (row['auto_record'] as int? ?? 1) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      );
  }
}

/// 从首次扣款日算第 k 期，k = 0 即首次扣款日。
DateTime nthCharge(DateTime start, CycleUnit unit, int every, int k) {
  if (every < 1) throw ArgumentError.value(every, 'every', '周期必须为正数');
  final n = every * k;
  return switch (unit) {
    CycleUnit.day => DateTime(start.year, start.month, start.day + n),
    CycleUnit.week => DateTime(start.year, start.month, start.day + n * 7),
    CycleUnit.month => _addMonths(start, n),
    CycleUnit.year => _addMonths(start, n * 12),
  };
}

/// 推算从 anchor 往后第一个 >= today 的扣款日。
DateTime nextDueAfter(DateTime anchor, CycleUnit unit, int every, DateTime today) {
  if (every < 1) throw ArgumentError.value(every, 'every', '周期必须为正数');
  final target = dateOnly(today);
  if (!anchor.isBefore(target)) return dateOnly(anchor);
  final elapsed = switch (unit) {
    CycleUnit.day => daysBetween(anchor, target),
    CycleUnit.week => daysBetween(anchor, target) ~/ 7,
    CycleUnit.month => (target.year - anchor.year) * 12 + target.month - anchor.month,
    CycleUnit.year => target.year - anchor.year,
  };
  final k = elapsed ~/ every;
  final due = nthCharge(anchor, unit, every, k);
  return due.isBefore(target) ? nthCharge(anchor, unit, every, k + 1) : due;
}

/// 编辑后的下次扣款日。界面预览和保存共用，避免两边算得不一样。
DateTime dueAfterEdit(Subscription old,
    {required DateTime start, required CycleUnit unit, required int every,
    required SubStatus status, required DateTime now}) {
  final today = dateOnly(now);
  // 编辑名称、金额等不重置进度。恢复时直接略过暂停期间的期次。
  if (old.startDate == dateOnly(start) && old.cycleUnit == unit && old.cycleEvery == every) {
    final resumed = !old.isActive && status == SubStatus.active && old.nextDue.isBefore(today);
    return resumed ? nextDueAfter(start, unit, every, today) : old.nextDue;
  }
  // 到期未处理的一期不能因为改期而消失，从原定日期起重新对齐。
  if (old.isActive && !old.nextDue.isAfter(today)) {
    return nextDueAfter(start, unit, every, old.nextDue);
  }
  final todayHandled = old.nextDue.isAfter(today) &&
      nextDueAfter(old.startDate, old.cycleUnit, old.cycleEvery, today) == today;
  var due = nextDueAfter(start, unit, every,
      todayHandled ? DateTime(today.year, today.month, today.day + 1) : today);
  final sameCycle = unit == old.cycleUnit && every == old.cycleEvery;
  if (!old.isActive || !sameCycle || !old.nextDue.isAfter(old.startDate)) return due;
  // 只挪动日期时，本期通常已经扣过。取离原定下次最近的一期，避免同一期记两笔。
  while (due.isBefore(old.nextDue)) {
    final next = nextDueAfter(start, unit, every, DateTime(due.year, due.month, due.day + 1));
    if (daysBetween(old.nextDue, next).abs() >= daysBetween(due, old.nextDue)) break;
    due = next;
  }
  return due;
}

/// 月份加法：保留日（31号加一个月 → 目标月末日）。
DateTime _addMonths(DateTime d, int months) {
  final totalMonths = d.month - 1 + months;
  final year = d.year + totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, d.day.clamp(1, lastDay));
}
