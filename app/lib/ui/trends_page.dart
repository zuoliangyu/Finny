import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../state/app_state.dart';
import 'search_page.dart';
import 'theme.dart';

class TrendsPage extends StatefulWidget {
  const TrendsPage({super.key, required this.state});
  final AppState state;

  @override
  State<TrendsPage> createState() => _TrendsPageState();
}

class _TrendsPageState extends State<TrendsPage> {
  TrendMode _mode = TrendMode.month;
  TrendData? _data;
  int _token = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = ++_token;
    final data = await widget.state.trend(_mode);
    if (!mounted || token != _token) return;
    setState(() => _data = data);
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    return Scaffold(
      appBar: AppBar(title: const Text('趋势')),
      body: Narrow(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            SegmentedButton<TrendMode>(
              segments: const [
                ButtonSegment(value: TrendMode.week, label: Text('周')),
                ButtonSegment(value: TrendMode.month, label: Text('月')),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (s) {
                setState(() => _mode = s.first);
                _load();
              },
            ),
            const SizedBox(height: 12),
            if (d == null)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else ...[
              _cumulativeCard(d),
              _historyCard(d),
              _categoryCard(d),
            ],
          ],
        ),
      ),
    );
  }

  Widget _cumulativeCard(TrendData d) {
    final prevName = d.mode == TrendMode.month ? '上月' : '上周';
    final thisName = d.mode == TrendMode.month ? '本月' : '本周';
    final change = d.changeVsPrevious;
    final over = d.budget != null && d.projected != null && d.projected! > d.budget!;
    return FCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text(d.title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text(d.rangeLabel, style: const TextStyle(fontSize: 12, color: FinnyColors.ink3)),
          ]),
          const SizedBox(height: 6),
          Wrap(spacing: 12, runSpacing: 4, children: [
            _legend(FinnyColors.green, thisName),
            _legend(FinnyColors.prev, prevName),
            if ((d.budget ?? 0) > 0) _legend(FinnyColors.orange, '预算节奏', dashed: true),
            if ((d.budget ?? 0) < 0)
              Text('可用预算 ¥${formatYuan(d.budget!)}', style: const TextStyle(fontSize: 12, color: FinnyColors.red)),
            if (d.projected != null) _legend(FinnyColors.green.withValues(alpha: 0.6), '按当前速度', dashed: true),
          ]),
          const SizedBox(height: 8),
          SizedBox(height: 190, child: CumulativeChart(data: d)),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: _kpi('已花', '¥${formatYuan(d.spent)}')),
            const SizedBox(width: 8),
            Expanded(
              child: _kpi(
                '比$prevName同期',
                change == null ? '—' : '${change >= 0 ? '↑' : '↓'} ${(change.abs() * 100).toStringAsFixed(1)}%',
                color: change == null ? null : (change > 0 ? FinnyColors.red : FinnyColors.green),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _kpi(
                d.mode == TrendMode.month ? '月底预计' : '周末预计',
                d.projected == null ? '—' : '¥${formatYuan(d.projected!, decimals: false)}',
                color: over ? FinnyColors.red : null,
              ),
            ),
          ]),
        ],
      ),
    );
  }

  Widget _historyCard(TrendData d) {
    final title = d.mode == TrendMode.month ? '近 6 个月' : '近 8 周';
    final budget = d.history.map((e) => e.budget).whereType<int>().lastOrNull;
    return FCard(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const Spacer(),
            if (budget != null)
              Text(d.mode == TrendMode.month ? '虚线为各月可用预算' : '虚线为每周预算 ¥${formatYuan(budget, decimals: false)}',
                  style: const TextStyle(fontSize: 12, color: FinnyColors.ink3)),
          ]),
          const SizedBox(height: 8),
          SizedBox(height: 150, child: HistoryChart(bars: d.history)),
        ],
      ),
    );
  }

  Widget _categoryCard(TrendData d) {
    final prevName = d.mode == TrendMode.month ? '上月' : '上周';
    final maxValue = d.categoryChanges.fold<int>(0, (m, c) => math.max(m, c.current));
    return FCard(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            const Text('分类变化', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const Spacer(),
            Text('对比$prevName同期', style: const TextStyle(fontSize: 12, color: FinnyColors.ink3)),
          ]),
          const SizedBox(height: 4),
          if (d.categoryChanges.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 14),
              child: Text('还没有数据', style: TextStyle(color: FinnyColors.ink3)),
            ),
          for (final ch in d.categoryChanges)
            InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => _openCategory(d, ch.categoryId),
              child: _categoryRow(ch, maxValue),
            ),
        ],
      ),
    );
  }

  Future<void> _openCategory(TrendData data, int id) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SearchPage(
        state: widget.state,
        categoryId: id,
        range: (start: data.start, end: data.end),
      ),
    ));
    if (mounted) await _load();
  }

  Widget _categoryRow(CategoryChange ch, int maxValue) {
    final c = widget.state.categoryById(ch.categoryId);
    final ratio = ch.ratio;
    final width = maxValue == 0 ? 0.0 : ch.current / maxValue;
    String diff;
    Color diffColor;
    if (ratio == null) {
      diff = ch.current > 0 ? '新增' : '—';
      diffColor = FinnyColors.ink3;
    } else {
      diff = '${ratio >= 0 ? '↑' : '↓'}${(ratio.abs() * 100).round()}%';
      diffColor = ratio > 0 ? FinnyColors.red : FinnyColors.green;
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(children: [
        CategoryBadge(name: c.name, icon: c.icon, color: c.color, size: 28),
        const SizedBox(width: 10),
        SizedBox(width: 40, child: Text(c.name, style: const TextStyle(fontSize: 13),
            maxLines: 1, overflow: TextOverflow.ellipsis)),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: Stack(children: [
              Container(height: 6, color: FinnyColors.track),
              FractionallySizedBox(
                widthFactor: width.clamp(0.0, 1.0),
                child: Container(height: 6, color: Color(c.color).withValues(alpha: 0.7)),
              ),
            ]),
          ),
        ),
        SizedBox(
          width: 78,
          child: Text('¥${formatYuan(ch.current)}',
              textAlign: TextAlign.right, style: const TextStyle(fontSize: 13).merge(numStyle)),
        ),
        SizedBox(
          width: 50,
          child: Text(diff, textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: diffColor)),
        ),
        const Icon(Icons.chevron_right, color: FinnyColors.ink3, size: 16),
      ]),
    );
  }

  Widget _legend(Color color, String label, {bool dashed = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(size: const Size(14, 3), painter: _LegendPainter(color, dashed)),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(fontSize: 11, color: FinnyColors.ink2)),
        ],
      );

  Widget _kpi(String label, String value, {Color? color}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(color: FinnyColors.bg, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 11, color: FinnyColors.ink2)),
            const SizedBox(height: 1),
            Text(value,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: color ?? FinnyColors.ink)
                    .merge(numStyle)),
          ],
        ),
      );
}

class _LegendPainter extends CustomPainter {
  _LegendPainter(this.color, this.dashed);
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
  bool shouldRepaint(_LegendPainter old) => old.color != color || old.dashed != dashed;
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
