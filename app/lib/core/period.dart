/// 预算周期：从每月起始日到下个月起始日的前一天。
///
/// 起始日限制在 1–28，避免 2 月没有 30 号之类的问题。
class Period {
  Period._(this.start, this.startDay);

  /// 周期第一天 0 点（本地时间）。
  final DateTime start;
  final int startDay;

  /// 下个周期第一天 0 点，不含。
  DateTime get end => DateTime(start.year, start.month + 1, startDay);

  static int clampStartDay(int day) => day.clamp(1, 28);

  factory Period.containing(DateTime date, int startDay) {
    final s = clampStartDay(startDay);
    if (date.day >= s) return Period._(DateTime(date.year, date.month, s), s);
    return Period._(DateTime(date.year, date.month - 1, s), s);
  }

  /// 由 [key]（`2026-12`）还原周期。
  factory Period.fromKey(String key, int startDay) {
    final parts = key.split('-');
    final s = clampStartDay(startDay);
    return Period._(DateTime(int.parse(parts[0]), int.parse(parts[1]), s), s);
  }

  Period get previous =>
      Period._(DateTime(start.year, start.month - 1, startDay), startDay);
  Period get next => Period._(end, startDay);

  /// 用周期开始的年月做键，字符串比较即可排序。
  String get key =>
      '${start.year.toString().padLeft(4, '0')}-${start.month.toString().padLeft(2, '0')}';

  int get days => daysBetween(start, end);

  bool contains(DateTime t) => !t.isBefore(start) && t.isBefore(end);

  /// 第几天（从 0 开始）。
  int dayIndexOf(DateTime t) => daysBetween(start, t);

  DateTime dayAt(int index) => DateTime(start.year, start.month, start.day + index);

  String get label {
    if (startDay == 1) return '${start.year}年${start.month}月';
    final last = DateTime(end.year, end.month, end.day - 1);
    return '${start.month}月${start.day}日–${last.month}月${last.day}日';
  }

  /// 简短标签，用于图表横轴。
  String get shortLabel => '${start.month}月';

  /// 选择往期时，自定义周期也显示年份，避免跨年后重名。
  String get historyLabel => startDay == 1 ? label : '${start.year}年$label';

  @override
  bool operator ==(Object other) =>
      other is Period && other.start == start && other.startDay == startDay;

  @override
  int get hashCode => Object.hash(start, startDay);
}

/// 按自然日计算相差天数，不受夏令时影响。
int daysBetween(DateTime a, DateTime b) {
  final ua = DateTime.utc(a.year, a.month, a.day);
  final ub = DateTime.utc(b.year, b.month, b.day);
  return ub.difference(ua).inDays;
}

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// 与时区无关的日期，存成 20261220 这样的整数，可直接比较大小。
int dayKey(DateTime d) => d.year * 10000 + d.month * 100 + d.day;

/// [dayKey] 的逆运算，不是真实日期时返回 null。
DateTime? parseDayKey(int key) {
  final year = key ~/ 10000, month = key ~/ 100 % 100, day = key % 100;
  if (key <= 0 || year < 1 || year >= 20000) return null;
  final date = DateTime(year, month, day);
  return date.month == month && date.day == day ? date : null;
}

/// 周一为一周开始。
DateTime weekStart(DateTime d) {
  final day = dateOnly(d);
  return DateTime(day.year, day.month, day.day - (day.weekday - 1));
}

const weekdayNames = ['一', '二', '三', '四', '五', '六', '日'];
