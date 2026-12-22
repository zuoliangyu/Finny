import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/money.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 首页预算卡：剩余、今日还可花、进度条和一句节奏提示。
class BudgetCard extends StatelessWidget {
  const BudgetCard({super.key, required this.status, required this.onTap});
  final BudgetStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = status;
    final c = context.colors;
    final remaining = s.remaining;
    final over = s.overBudget;
    final today = s.isCurrent ? s.todayAllowance : null;
    final used = s.usedRatio;
    final hint = _hint(s);
    final label = remaining == null
        ? (s.isCurrent ? '本月已花' : '${s.period.historyLabel}共花')
        : s.isCurrent
            ? (over ? '本月已超支' : '本月剩余')
            : '${s.period.historyLabel}${over ? '超支' : '结余'}';
    return FCard(
      onTap: onTap,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // 字号放大后「今日」自动换到下一行。
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.end,
          spacing: 24,
          runSpacing: 12,
          children: [
            _figure(context, label, remaining?.abs() ?? s.spent, 32, over ? c.red : c.ink),
            if (today != null)
              _figure(context, today < 0 ? '今日超支' : '今日还可花', today.abs(), 18, today < 0 ? c.red : c.ink),
          ],
        ),
        if (used != null) ...[
          const SizedBox(height: 18),
          _ProgressBar(used: used, today: s.isCurrent ? s.timeRatio : null),
        ],
        const SizedBox(height: 12),
        if (remaining == null)
          Text(s.isCurrent ? '设置月预算，查看每天还能花多少' : '未设预算，点按补上',
              style: TextStyle(fontSize: 13, color: c.accent))
        else
          Wrap(alignment: WrapAlignment.spaceBetween, spacing: 16, runSpacing: 2, children: [
            Text('已用 ${formatMoney(s.spent)}${used == null ? '' : ' · ${(used * 100).round()}%'}',
                style: context.caption.merge(numStyle)),
            Text('预算 ${formatMoney(s.budget!)}', style: context.caption.merge(numStyle)),
          ]),
        if (hint != null) ...[
          const SizedBox(height: 4),
          Text(hint, style: context.caption),
        ],
      ]),
    );
  }

  Widget _figure(BuildContext context, String label, int cents, double size, Color color) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 13, color: context.colors.ink3)),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(formatMoney(cents),
                style: TextStyle(fontSize: size, height: 1.25, fontWeight: FontWeight.w600, color: color)
                    .merge(numStyle)),
          ),
        ],
      );

  String? _hint(BudgetStatus s) {
    if (!s.isCurrent || !s.hasBudget) return null;
    if (s.budget! < 0) return '往月累计超支超过本月预算，还有 ${formatMoney(-s.budget!)} 未抵扣';
    if (s.overBudget) return null;
    final gap = ((s.paceGap ?? 0) * 100).round();
    final pace = gap > 2 ? '花得比时间进度快 $gap%，' : '';
    return '$pace剩余 ${s.daysLeft} 天，每天约可花 ${formatMoney(s.dailyQuota ?? 0, decimals: false)}';
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.used, required this.today});
  final double used;

  /// 时间进度，往期不显示。
  final double? today;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final mark = today;
    final color = used > 1 ? c.red : mark != null && used - mark > 0.02 ? c.orange : c.accent;
    return SizedBox(
      height: 12,
      child: LayoutBuilder(builder: (context, box) {
        Widget bar(double width, Color color) => Positioned(
              left: 0,
              top: 3,
              child: Container(
                width: width,
                height: 6,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)),
              ),
            );
        return Stack(children: [
          bar(box.maxWidth, c.muted),
          bar(box.maxWidth * used.clamp(0.0, 1.0), color),
          if (mark != null)
            Positioned(
              left: (box.maxWidth * mark).clamp(0.0, box.maxWidth - 2),
              child: Tooltip(
                message: '今天',
                child: Container(width: 2, height: 12, color: c.ink2),
              ),
            ),
        ]);
      }),
    );
  }
}
