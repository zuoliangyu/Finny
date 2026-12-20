import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/trend_data.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/search/search_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:finny/ui/trends/trend_charts.dart';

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
          CustomPaint(size: const Size(14, 3), painter: LegendPainter(color, dashed)),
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
