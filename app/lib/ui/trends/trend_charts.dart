import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/trend_data.dart';
import 'package:finny/ui/theme/theme.dart';

class LegendPainter extends CustomPainter {
  LegendPainter(this.color, this.dashed);
  final Color color;
  final bool dashed;

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 2.5;
    final y = size.height / 2;
    if (!dashed) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
    } else {
      canvas.drawLine(Offset(0, y), Offset(5, y), p);
      canvas.drawLine(Offset(9, y), Offset(size.width, y), p);
    }
  }

  @override
  bool shouldRepaint(LegendPainter old) => old.color != color || old.dashed != dashed;
}

/// 「好看」的纵轴上限：1/2/2.5/5 × 10^n。
int niceCeil(int cents) {
  if (cents <= 0) return 10000;
  final v = cents.toDouble();
  final mag = math.pow(10, (math.log(v) / math.ln10).floor()).toDouble();
  for (final m in [1.0, 2.0, 2.5, 5.0, 10.0]) {
    if (m * mag >= v) return (m * mag).round();
  }
  return (10 * mag).round();
}

void _dashedLine(Canvas canvas, Offset a, Offset b, Paint paint, {double dash = 5, double gap = 4}) {
  final total = (b - a).distance;
  if (total == 0) return;
  final dir = (b - a) / total;
  var d = 0.0;
  while (d < total) {
    final e = math.min(d + dash, total);
    canvas.drawLine(a + dir * d, a + dir * e, paint);
    d = e + gap;
  }
}

/// 累计支出曲线：本期 / 上期 / 预算节奏 / 按当前速度推算。鼠标悬停显示当天累计。
class CumulativeChart extends StatefulWidget {
  const CumulativeChart({super.key, required this.data});
  final TrendData data;

  @override
  State<CumulativeChart> createState() => _CumulativeChartState();
}

class _CumulativeChartState extends State<CumulativeChart> {
  int? _hover;

  void _update(Offset pos, Size size) {
    final d = widget.data;
    if (d.current.isEmpty) return;
    final geo = _ChartGeometry(size, d);
    final i = ((pos.dx - geo.left) / geo.stepX).round().clamp(0, d.current.length - 1);
    if (i != _hover) setState(() => _hover = i);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth, box.maxHeight);
      return MouseRegion(
        onHover: (e) => _update(e.localPosition, size),
        onExit: (_) => setState(() => _hover = null),
        child: GestureDetector(
          onTapDown: (e) => _update(e.localPosition, size),
          onPanUpdate: (e) => _update(e.localPosition, size),
          child: CustomPaint(size: size, painter: _CumulativePainter(widget.data, _hover)),
        ),
      );
    });
  }
}

class _ChartGeometry {
  _ChartGeometry(this.size, TrendData d) {
    final peak = [
      ...d.current,
      ...d.previous,
      d.budget ?? 0,
      d.projected ?? 0,
    ].fold<int>(0, math.max);
    maxY = niceCeil((peak * 1.05).round());
    stepX = d.days <= 1 ? 0 : (size.width - left - right) / (d.days - 1);
  }

  final Size size;
  final double left = 34;
  final double right = 8;
  final double top = 16;
  final double bottom = 20;
  late final int maxY;
  late final double stepX;

  double x(num i) => left + i * stepX;
  double y(num cents) => top + (size.height - top - bottom) * (1 - cents / maxY);
}

class _CumulativePainter extends CustomPainter {
  _CumulativePainter(this.d, this.hover);
  final TrendData d;
  final int? hover;

  @override
  void paint(Canvas canvas, Size size) {
    final g = _ChartGeometry(size, d);
    final grid = Paint()
      ..color = FinnyColors.track
      ..strokeWidth = 1;
    for (var k = 0; k <= 3; k++) {
      final v = g.maxY * k / 3;
      final yy = g.y(v);
      canvas.drawLine(Offset(g.left, yy), Offset(size.width - g.right, yy), grid);
      _text(canvas, formatCompact(v.round()), Offset(g.left - 6, yy), align: TextAlign.right);
    }
    d.xLabels.forEach((i, label) {
      _text(canvas, label, Offset(g.x(i), size.height - 8), align: TextAlign.center);
    });

    if ((d.budget ?? 0) > 0) {
      final p = Paint()
        ..color = FinnyColors.orange
        ..strokeWidth = 1.6;
      _dashedLine(canvas, Offset(g.x(0), g.y(d.budget! / d.days)), Offset(g.x(d.days - 1), g.y(d.budget!)), p);
    }

    _polyline(canvas, g, d.previous.take(d.days).toList(), FinnyColors.prev, 2);
    _polyline(canvas, g, d.current, FinnyColors.green, 2.6);

    if (d.current.isNotEmpty) {
      final lastI = d.current.length - 1;
      final last = Offset(g.x(lastI), g.y(d.current.last));
      if (d.projected != null && lastI < d.days - 1) {
        final end = Offset(g.x(d.days - 1), g.y(d.projected!));
        _dashedLine(
            canvas,
            last,
            end,
            Paint()
              ..color = FinnyColors.green.withValues(alpha: 0.6)
              ..strokeWidth = 2,
            dash: 3);
        canvas.drawCircle(end, 3, Paint()..color = Colors.white);
        canvas.drawCircle(
            end,
            3,
            Paint()
              ..color = FinnyColors.green
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6);
        final over = d.budget != null && d.projected! > d.budget!;
        _text(canvas, '≈${formatYuan(d.projected!, decimals: false)}', end + const Offset(-2, -10),
            align: TextAlign.right, color: over ? FinnyColors.red : FinnyColors.ink2);
      }
      canvas.drawCircle(last, 5, Paint()..color = Colors.white);
      canvas.drawCircle(last, 4, Paint()..color = FinnyColors.green);
    }

    final h = hover;
    if (h != null && h < d.current.length) {
      final pt = Offset(g.x(h), g.y(d.current[h]));
      canvas.drawLine(Offset(pt.dx, g.top), Offset(pt.dx, size.height - g.bottom),
          Paint()
            ..color = FinnyColors.ink3
            ..strokeWidth = 1);
      canvas.drawCircle(pt, 4, Paint()..color = FinnyColors.ink);
      final dayAmount = d.current[h] - (h == 0 ? 0 : d.current[h - 1]);
      final label = '${d.currentDayLabels[h]}  当天 ¥${formatYuan(dayAmount)}  累计 ¥${formatYuan(d.current[h])}';
      final tp = _layout(label, color: Colors.white, size: 11);
      var bx = pt.dx - tp.width / 2 - 8;
      bx = bx.clamp(0.0, size.width - tp.width - 16);
      final rect = RRect.fromRectAndRadius(Rect.fromLTWH(bx, 0, tp.width + 16, tp.height + 8), const Radius.circular(8));
      canvas.drawRRect(rect, Paint()..color = FinnyColors.ink);
      tp.paint(canvas, Offset(bx + 8, 4));
    }
  }

  void _polyline(Canvas canvas, _ChartGeometry g, List<int> values, Color color, double width) {
    if (values.isEmpty) return;
    final path = Path()..moveTo(g.x(0), g.y(values[0]));
    for (var i = 1; i < values.length; i++) {
      path.lineTo(g.x(i), g.y(values[i]));
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeJoin = StrokeJoin.round);
  }

  @override
  bool shouldRepaint(_CumulativePainter old) => old.d != d || old.hover != hover;
}

/// 近几期总额折线，超预算的点标红，本期为空心点。
class HistoryChart extends StatelessWidget {
  const HistoryChart({super.key, required this.bars});
  final List<HistoryBar> bars;

  @override
  Widget build(BuildContext context) => CustomPaint(size: Size.infinite, painter: _HistoryPainter(bars));
}

class _HistoryPainter extends CustomPainter {
  _HistoryPainter(this.bars);
  final List<HistoryBar> bars;

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    const left = 24.0, right = 24.0, top = 22.0, bottom = 22.0;
    final peak = bars.fold<int>(0, (m, b) => math.max(m, math.max(b.total, b.budget ?? 0)));
    final minY = bars.fold<int>(0, (m, b) => math.min(m, b.budget ?? 0));
    final maxY = peak == 0 && minY < 0 ? 0 : niceCeil((peak * 1.1).round());
    final step = bars.length == 1 ? 0.0 : (size.width - left - right) / (bars.length - 1);
    double x(int i) => left + i * step;
    double y(int v) => top + (size.height - top - bottom) * (maxY - v) / (maxY - minY);

    if (minY < 0) {
      canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)), Paint()..color = FinnyColors.line);
    }

    final budgetLine = Paint()
      ..color = FinnyColors.orange
      ..strokeWidth = 1.4;
    for (var i = 0; i < bars.length; i++) {
      final budget = bars[i].budget;
      if (budget == null) continue;
      final from = i == 0 ? 0.0 : x(i) - step / 2;
      while (i + 1 < bars.length && bars[i + 1].budget == budget) {
        i++;
      }
      final to = i == bars.length - 1 ? size.width : x(i) + step / 2;
      _dashedLine(canvas, Offset(from, y(budget)), Offset(to, y(budget)), budgetLine);
    }

    final line = Paint()
      ..color = FinnyColors.green
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeJoin = StrokeJoin.round;
    final completed = bars.where((b) => !b.isCurrent).length;
    final path = Path();
    for (var i = 0; i < completed; i++) {
      final p = Offset(x(i), y(bars[i].total));
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path, line);
    if (completed > 0 && completed < bars.length) {
      _dashedLine(
          canvas,
          Offset(x(completed - 1), y(bars[completed - 1].total)),
          Offset(x(completed), y(bars[completed].total)),
          Paint()
            ..color = FinnyColors.green.withValues(alpha: 0.6)
            ..strokeWidth = 2,
          dash: 3);
    }

    for (var i = 0; i < bars.length; i++) {
      final b = bars[i];
      final p = Offset(x(i), y(b.total));
      final over = b.budget != null && b.total > b.budget!;
      if (b.isCurrent) {
        canvas.drawCircle(p, 3.6, Paint()..color = Colors.white);
        canvas.drawCircle(
            p,
            3.6,
            Paint()
              ..color = FinnyColors.green
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.8);
      } else {
        canvas.drawCircle(p, 5, Paint()..color = Colors.white);
        canvas.drawCircle(p, 3.6, Paint()..color = over ? FinnyColors.red : FinnyColors.green);
      }
      final label = '${formatYuan(b.total, decimals: false)}${b.isCurrent ? ' 至今' : ''}';
      final above = p.dy - 12 > 4;
      _text(canvas, label, Offset(p.dx, above ? p.dy - 12 : p.dy + 12),
          align: TextAlign.center, color: over ? FinnyColors.red : FinnyColors.ink2);
      _text(canvas, b.label, Offset(p.dx, size.height - 8), align: TextAlign.center);
    }
  }

  @override
  bool shouldRepaint(_HistoryPainter old) => old.bars != bars;
}

TextPainter _layout(String text, {Color color = FinnyColors.ink3, double size = 9.5}) {
  return TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontSize: size, color: color, fontFamilyFallback: const ['Microsoft YaHei UI']),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
}

/// 以 [anchor] 为基准绘制文字：竖直居中，水平按 [align] 对齐。
void _text(Canvas canvas, String text, Offset anchor, {TextAlign align = TextAlign.left, Color? color}) {
  final tp = _layout(text, color: color ?? FinnyColors.ink3);
  final dx = switch (align) {
    TextAlign.right => anchor.dx - tp.width,
    TextAlign.center => anchor.dx - tp.width / 2,
    _ => anchor.dx,
  };
  tp.paint(canvas, Offset(dx, anchor.dy - tp.height / 2));
}
