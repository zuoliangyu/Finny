import 'period.dart';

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

  /// 本周期可用预算（含顺延的上期结余），未设置预算时为 null。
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
      budget == null || budget == 0 ? null : spent / budget!;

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
      quota = (remainingAtDayStart / daysLeft).floor();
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

  /// 结余顺延：上期没花完的部分加到本期，超支不倒扣。
  static int carryOver({required int? previousBudget, required int previousSpent}) {
    if (previousBudget == null) return 0;
    final left = previousBudget - previousSpent;
    return left > 0 ? left : 0;
  }
}
