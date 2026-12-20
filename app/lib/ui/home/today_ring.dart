import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/money.dart';
import 'package:finny/ui/theme/theme.dart';

/// 今日还可花的圆环。超支时变红。
class TodayRing extends StatelessWidget {
  const TodayRing({super.key, required this.status});
  final BudgetStatus status;

  @override
  Widget build(BuildContext context) {
    final allowance = status.todayAllowance!;
    final quota = status.dailyQuota ?? 0;
    final over = allowance < 0;
    final progress = quota <= 0 ? 1.0 : (status.spentToday / quota).clamp(0.0, 1.0);
    final color = over ? FinnyColors.red : FinnyColors.orange;
    return SizedBox(
      width: 92,
      height: 92,
      child: CustomPaint(
        painter: _RingPainter(progress: progress, color: color),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(over ? '今日超支' : '今日还可花',
                  style: TextStyle(fontSize: 11, color: over ? FinnyColors.red : FinnyColors.ink3)),
              const SizedBox(height: 2),
              Text(
                '¥${formatYuan(allowance.abs())}',
                style: TextStyle(
                  fontSize: allowance.abs() >= 100000 ? 13 : 16,
                  fontWeight: FontWeight.w700,
                  color: over ? FinnyColors.red : FinnyColors.ink,
                ).merge(numStyle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.progress, required this.color});
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width / 2 - 4;
    final track = Paint()
      ..color = FinnyColors.track
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7;
    canvas.drawCircle(center, radius, track);
    if (progress <= 0) return;
    final arc = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius), -math.pi / 2,
        2 * math.pi * progress, false, arc);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.progress != progress || old.color != color;
}
