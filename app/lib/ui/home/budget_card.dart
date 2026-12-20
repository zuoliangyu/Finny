import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/money.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:finny/ui/home/today_ring.dart';

/// 首页预算卡：剩余、今日还可花、进度条和节奏提示。
class BudgetCard extends StatelessWidget {
  const BudgetCard({super.key, required this.status, required this.onTap});
  final BudgetStatus status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = status;
    return GestureDetector(
      onTap: onTap,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: FCard(child: s.hasBudget ? _withBudget(s) : _noBudget(s)),
      ),
    );
  }

  Widget _label(String text) => Container(
        padding: const EdgeInsets.only(left: 7),
        decoration: const BoxDecoration(
          border: Border(left: BorderSide(color: FinnyColors.green, width: 3)),
        ),
        child: Text(text, style: const TextStyle(fontSize: 13, color: FinnyColors.ink2)),
      );

  Widget _big(int cents, {Color color = FinnyColors.ink}) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text.rich(
          TextSpan(children: [
            const TextSpan(text: '¥', style: TextStyle(fontSize: 22)),
            TextSpan(text: formatYuan(cents)),
          ]),
          style: TextStyle(fontSize: 36, fontWeight: FontWeight.w700, color: color).merge(numStyle),
        ),
      );

  Widget _noBudget(BudgetStatus s) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label(s.isCurrent ? '本月已花' : '${s.period.historyLabel} 共花'),
          _big(s.spent),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: FinnyColors.greenSoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Text('还没设置月预算，点这里设置',
                style: TextStyle(fontSize: 13, color: FinnyColors.green)),
          ),
        ],
      );

  Widget _withBudget(BudgetStatus s) {
    final remaining = s.remaining!;
    final over = remaining < 0;
    final used = s.usedRatio;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _label(s.isCurrent ? (over ? '本月已超支' : '本月预算剩余')
                      : '${s.period.historyLabel} ${over ? '超支' : '结余'}'),
                  _big(remaining.abs(), color: over ? FinnyColors.red : FinnyColors.ink),
                ],
              ),
            ),
            if (s.isCurrent && s.todayAllowance != null) TodayRing(status: s),
          ],
        ),
        const SizedBox(height: 14),
        if (used != null) _ProgressBar(used: used, time: s.timeRatio, showToday: s.isCurrent),
        const SizedBox(height: 8),
        DefaultTextStyle(
          style: const TextStyle(fontSize: 13, color: FinnyColors.ink2).merge(numStyle),
          child: Row(
            children: [
              Text('已用 ¥${formatYuan(s.spent)}'),
              const Spacer(),
              Text('预算 ¥${formatYuan(s.budget!)}'),
            ],
          ),
        ),
        if (s.isCurrent) ..._hint(s),
      ],
    );
  }

  List<Widget> _hint(BudgetStatus s) {
    String? text;
    var bg = FinnyColors.orangeSoft;
    var fg = FinnyColors.orangeText;
    final quota = s.dailyQuota ?? 0;
    if (s.overBudget) {
      text = s.budget! < 0
          ? '往月累计超支已超过本月基础预算，仍有 ¥${formatYuan(-s.budget!)} 未抵扣。'
          : '本月预算已用完，超出 ¥${formatYuan(-s.remaining!)}。';
      bg = const Color(0xFFFBE7E4);
      fg = FinnyColors.red;
    } else if ((s.paceGap ?? 0) > 0.02) {
      text = '花费比时间进度快 ${((s.paceGap!) * 100).round()}%。'
          '剩余 ${s.daysLeft} 天，每天约可花 ¥${formatYuan(quota, decimals: false)}。';
    } else if ((s.paceGap ?? 0) < -0.02) {
      text = '比时间进度慢 ${(-(s.paceGap!) * 100).round()}%，节奏不错。'
          '剩余 ${s.daysLeft} 天，每天约可花 ¥${formatYuan(quota, decimals: false)}。';
      bg = FinnyColors.greenSoft;
      fg = FinnyColors.green;
    }
    if (text == null) return const [];
    return [
      const SizedBox(height: 14),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
        child: Text(text, style: TextStyle(fontSize: 13, color: fg, height: 1.5)),
      ),
    ];
  }
}

class _ProgressBar extends StatelessWidget {
  const _ProgressBar({required this.used, required this.time, required this.showToday});
  final double used;
  final double time;
  final bool showToday;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 46,
      child: LayoutBuilder(builder: (context, box) {
        final w = box.maxWidth;
        final fill = used.clamp(0.0, 1.0);
        final pctLeft = (w * fill).clamp(24.0, w - 24);
        final markLeft = w * time.clamp(0.0, 1.0);
        final over = used > 1;
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: pctLeft - 30,
              width: 60,
              top: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(
                    color: over ? const Color(0xFFFBE7E4) : FinnyColors.orangeSoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text('已用 ${(used * 100).round()}%',
                      style: TextStyle(
                          fontSize: 11, color: over ? FinnyColors.red : FinnyColors.orange)),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 22,
              height: 8,
              child: Container(
                decoration: BoxDecoration(
                  color: FinnyColors.track,
                  borderRadius: BorderRadius.circular(99),
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: 22,
              height: 8,
              width: w * fill,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(99),
                  gradient: LinearGradient(
                    colors: over
                        ? const [FinnyColors.orange, FinnyColors.red]
                        : const [FinnyColors.green, Color(0xFFE0A23A)],
                  ),
                ),
              ),
            ),
            if (showToday)
              Positioned(
                left: markLeft - 1,
                top: 17,
                width: 2,
                height: 18,
                child: Container(
                  decoration: BoxDecoration(
                    color: FinnyColors.ink,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            if (showToday)
              Positioned(
                left: markLeft - 20,
                width: 40,
                top: 36,
                child: const Center(
                  child: Text('今天', style: TextStyle(fontSize: 10, color: FinnyColors.ink2)),
                ),
              ),
          ],
        );
      }),
    );
  }
}
