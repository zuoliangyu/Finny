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
  int daysUntilDue(DateTime today) {
    final d = DateTime(nextDue.year, nextDue.month, nextDue.day);
    final t = DateTime(today.year, today.month, today.day);
    return d.difference(t).inDays;
  }

  bool get isActive => status == SubStatus.active;

  String get cycleLabel {
    if (cycleEvery == 1) return '每${cycleUnit.label}';
    if (cycleUnit == CycleUnit.month && cycleEvery == 3) return '每季度';
    if (cycleUnit == CycleUnit.month && cycleEvery == 6) return '每半年';
    return '每 $cycleEvery ${cycleUnit.label}';
  }

  factory Subscription.fromRow(Map<String, Object?> row) => Subscription(
        id: row['id'] as int,
        name: row['name'] as String,
        icon: row['icon'] as String? ?? '📦',
        color: row['color'] as int? ?? 0xFF2F7D5B,
        amountCents: row['amount_cents'] as int,
        currency: row['currency'] as String? ?? 'CNY',
        cycleUnit: CycleUnit.parse(row['cycle_unit'] as String? ?? 'month'),
        cycleEvery: row['cycle_every'] as int? ?? 1,
        startDate: DateTime.fromMillisecondsSinceEpoch(row['start_date'] as int),
        nextDue: DateTime.fromMillisecondsSinceEpoch(row['next_due'] as int),
        categoryId: row['category_id'] as int?,
        note: row['note'] as String? ?? '',
        status: SubStatus.parse(row['status'] as String?),
        autoRecord: (row['auto_record'] as int? ?? 1) == 1,
        createdAt: DateTime.fromMillisecondsSinceEpoch(row['created_at'] as int),
      );

  Subscription copyWith({
    String? name,
    String? icon,
    int? color,
    int? amountCents,
    String? currency,
    CycleUnit? cycleUnit,
    int? cycleEvery,
    DateTime? startDate,
    DateTime? nextDue,
    int? categoryId,
    String? note,
    SubStatus? status,
    bool? autoRecord,
  }) =>
      Subscription(
        id: id,
        name: name ?? this.name,
        icon: icon ?? this.icon,
        color: color ?? this.color,
        amountCents: amountCents ?? this.amountCents,
        currency: currency ?? this.currency,
        cycleUnit: cycleUnit ?? this.cycleUnit,
        cycleEvery: cycleEvery ?? this.cycleEvery,
        startDate: startDate ?? this.startDate,
        nextDue: nextDue ?? this.nextDue,
        categoryId: categoryId ?? this.categoryId,
        note: note ?? this.note,
        status: status ?? this.status,
        autoRecord: autoRecord ?? this.autoRecord,
        createdAt: createdAt,
      );
}

/// 计算第 k 次扣款日（k ≥ 1），和 Calends 的 nthCharge 逻辑一致。
DateTime nthCharge(DateTime start, CycleUnit unit, int every, int k) {
  final n = every * k;
  return switch (unit) {
    CycleUnit.day => start.add(Duration(days: n)),
    CycleUnit.week => start.add(Duration(days: n * 7)),
    CycleUnit.month => _addMonths(start, n),
    CycleUnit.year => _addMonths(start, n * 12),
  };
}

/// 推算从 anchor 往后第一个 >= today 的扣款日。
DateTime nextDueAfter(DateTime anchor, CycleUnit unit, int every, DateTime today) {
  final todayOnly = DateTime(today.year, today.month, today.day);
  var d = DateTime(anchor.year, anchor.month, anchor.day);
  if (!d.isBefore(todayOnly)) return d;
  // 快速跳过：先用整数除法跳到大概位置
  final diff = todayOnly.difference(d).inDays;
  final cycleDays = _approxCycleDays(unit, every);
  if (cycleDays > 0) {
    final skip = diff ~/ cycleDays;
    if (skip > 1) d = nthCharge(anchor, unit, every, skip - 1);
  }
  while (d.isBefore(todayOnly)) {
    d = _addCycle(d, unit, every);
  }
  return d;
}

DateTime _addCycle(DateTime d, CycleUnit unit, int every) => switch (unit) {
      CycleUnit.day => d.add(Duration(days: every)),
      CycleUnit.week => d.add(Duration(days: every * 7)),
      CycleUnit.month => _addMonths(d, every),
      CycleUnit.year => _addMonths(d, every * 12),
    };

/// 月份加法：保留日（31号加一个月 → 目标月末日）。
DateTime _addMonths(DateTime d, int months) {
  final totalMonths = d.month - 1 + months;
  final year = d.year + totalMonths ~/ 12;
  final month = totalMonths % 12 + 1;
  final lastDay = DateTime(year, month + 1, 0).day;
  return DateTime(year, month, d.day.clamp(1, lastDay));
}

double _approxCycleDays(CycleUnit unit, int every) => switch (unit) {
      CycleUnit.day => every.toDouble(),
      CycleUnit.week => every * 7.0,
      CycleUnit.month => every * 30.44,
      CycleUnit.year => every * 365.25,
    };
