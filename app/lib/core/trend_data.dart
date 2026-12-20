enum TrendMode { week, month }

class HistoryBar {
  const HistoryBar(this.label, this.total, this.budget, {this.isCurrent = false});
  final String label;
  final int total;
  final int? budget;
  final bool isCurrent;
}

class CategoryChange {
  const CategoryChange(this.categoryId, this.current, this.previous);
  final int categoryId;
  final int current;
  final int previous;

  /// 相对上期同期的变化比例；上期为 0 时为 null。
  double? get ratio => previous == 0 ? null : (current - previous) / previous;
}

/// 趋势页需要的全部数据。所有金额单位为分。
class TrendData {
  const TrendData({
    required this.mode,
    required this.start,
    required this.end,
    required this.title,
    required this.rangeLabel,
    required this.days,
    required this.current,
    required this.previous,
    required this.xLabels,
    required this.budget,
    required this.projected,
    required this.spent,
    required this.previousSameDays,
    required this.history,
    required this.categoryChanges,
    required this.currentDayLabels,
  });

  final TrendMode mode;
  final DateTime start;
  /// 已统计账单的结束时间（不含）。
  final DateTime end;
  final String title;
  final String rangeLabel;

  /// 本期总天数（横轴长度）。
  final int days;

  /// 本期到今天为止的每日累计。
  final List<int> current;

  /// 上期整期的每日累计。
  final List<int> previous;
  final Map<int, String> xLabels;

  /// 本期预算（周视图按月预算折算），未设置为 null。
  final int? budget;
  final int? projected;
  final int spent;

  /// 上期同样天数时的累计，用于「比上期同期」。
  final int previousSameDays;
  final List<HistoryBar> history;
  final List<CategoryChange> categoryChanges;

  /// 每个点的日期文字，用于悬停提示。
  final List<String> currentDayLabels;

  double? get changeVsPrevious =>
      previousSameDays == 0 ? null : (spent - previousSameDays) / previousSameDays;
}
