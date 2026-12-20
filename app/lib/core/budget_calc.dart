import 'dart:collection';

import 'package:finny/core/period.dart';

/// YYYY-MM 从这一期起持续生效，only:YYYY-MM 只覆盖指定月份。
/// 两类设置独立保存，补录往月不会改变下一期的默认值。
class BudgetSchedule {
  static const singlePrefix = 'only:';
  static final _validKey = RegExp(r'^(?:only:)?\d{4}-(0[1-9]|1[0-2])$');
  static bool isValidKey(String key) => _validKey.hasMatch(key);

  final _recurring = SplayTreeMap<String, int>();
  final _single = <String, int>{};
  String? earliest;

  BudgetSchedule(List<Map<String, Object?>> rows) {
    for (final row in rows) {
      final key = row['period_key'] as String;
      final single = key.startsWith(singlePrefix);
      final month = single ? key.substring(singlePrefix.length) : key;
      (single ? _single : _recurring)[month] = row['amount'] as int;
      if (earliest == null || month.compareTo(earliest!) < 0) earliest = month;
    }
  }

  int? baseFor(String key) {
    final exact = _single[key] ?? _recurring[key];
    if (exact != null) return exact;
    final previous = _recurring.lastKeyBefore(key);
    return previous == null ? null : _recurring[previous];
  }
}

typedef BudgetMonth = ({Period period, int spent, int? base, int? budget});

/// 某个周期的预算状态。所有金额单位为分。
class BudgetStatus {
  const BudgetStatus({
    required this.period,
    required this.budget,
    required this.spent,
    required this.isCurrent,
    this.spentToday = 0,
    this.daysLeft = 0,
    this.todayAllowance,
    this.dailyQuota,
    this.timeRatio = 1,
  });

  final Period period;

  /// 本周期可用预算（含累计结余或超支），可为负数，未设置时为 null。
  final int? budget;
  final int spent;

  /// 周期是否包含今天。往期只看总数。
  final bool isCurrent;
  final int spentToday;

  /// 含今天在内还剩几天。
  final int daysLeft;

  /// 今天还可花多少；为负表示今日超支。
  final int? todayAllowance;

  /// 从今天开始平均每天能花多少（按今天开始前的剩余计算）。
  final int? dailyQuota;

  /// 时间进度 0–1，今天算已过完。
  final double timeRatio;

  bool get hasBudget => budget != null;
  int? get remaining => budget == null ? null : budget! - spent;
  double? get usedRatio =>
      budget == null || budget! <= 0 ? null : spent / budget!;

  /// 花钱进度比时间进度快多少（百分点），慢时为负。
  double? get paceGap => usedRatio == null ? null : usedRatio! - timeRatio;

  bool get overBudget => remaining != null && remaining! < 0;
  bool get overToday => todayAllowance != null && todayAllowance! < 0;
}

class BudgetCalculator {
  static BudgetStatus compute({
    required Period period,
    required int? budget,
    required int spent,
    required int spentToday,
    required DateTime now,
  }) {
    final isCurrent = period.contains(now);
    if (!isCurrent) {
      final past = period.end.isBefore(now) || period.end == dateOnly(now);
      return BudgetStatus(
        period: period,
        budget: budget,
        spent: spent,
        isCurrent: false,
        timeRatio: past ? 1 : 0,
      );
    }
    final elapsedIncludingToday = period.dayIndexOf(now) + 1;
    final daysLeft = period.days - elapsedIncludingToday + 1;
    int? allowance;
    int? quota;
    if (budget != null) {
      final remainingAtDayStart = budget - (spent - spentToday);
      // 以前的超支计入本期余额，不重复算作今天的消费。
      quota = remainingAtDayStart > 0 ? remainingAtDayStart ~/ daysLeft : 0;
      allowance = quota - spentToday;
    }
    return BudgetStatus(
      period: period,
      budget: budget,
      spent: spent,
      isCurrent: true,
      spentToday: spentToday,
      daysLeft: daysLeft,
      todayAllowance: allowance,
      dailyQuota: quota,
      timeRatio: elapsedIncludingToday / period.days,
    );
  }

  /// 上期可用预算已含此前的顺延。结余和超支原额转入下期，未设预算时中断。
  static int carryOver({required int? previousBudget, required int previousSpent}) {
    return previousBudget == null ? 0 : previousBudget - previousSpent;
  }
}
