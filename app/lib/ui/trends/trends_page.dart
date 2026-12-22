import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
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

  /// 默认跟随首页所选月份，可前后翻。
  late Period _month = widget.state.selectedPeriod;
  TrendData? _data;
  bool _failed = false;
  int _token = 0;

  bool get _ongoing => _mode == TrendMode.week || _month == widget.state.currentPeriod;

  @override
  void initState() {
    super.initState();
    _load();
    widget.state.addListener(_load);
  }

  @override
  void dispose() {
    widget.state.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final token = ++_token;
    TrendData? data;
    try {
      data = await widget.state.trend(_mode, month: _month);
    } catch (_) {
      // 下面统一显示重试。
    }
    if (!mounted || token != _token) return;
    setState(() {
      _data = data;
      _failed = data == null;
    });
  }

  void _show({TrendMode? mode, Period? month}) {
    _mode = mode ?? _mode;
    _month = month ?? _month;
    setState(() => _data = null);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final d = _data;
    final name = _mode == TrendMode.week ? '本周' : _ongoing ? '本月' : _month.shortLabel;
    final previous = _mode == TrendMode.week ? '上周' : _ongoing ? '上月' : _month.previous.shortLabel;
    return Scaffold(
      appBar: AppBar(title: const Text('趋势')),
      body: PageList(children: [
        SegmentedButton<TrendMode>(
          segments: const [
            ButtonSegment(value: TrendMode.week, label: Text('周')),
            ButtonSegment(value: TrendMode.month, label: Text('月')),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          onSelectionChanged: (s) => _show(mode: s.first),
        ),
        const SizedBox(height: 12),
        if (_mode == TrendMode.month)
          Row(children: [
            IconButton(
              tooltip: '上个月',
              onPressed: () => _show(month: _month.previous),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: Text(_month.historyLabel,
                  textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle),
            ),
            IconButton(
              tooltip: '下个月',
              onPressed: _ongoing ? null : () => _show(month: _month.next),
              icon: const Icon(Icons.chevron_right),
            ),
          ]),
        if (_failed)
          TextButton(onPressed: _show, child: const Text('加载失败，点击重试'))
        else if (d == null)
          const Padding(
            padding: EdgeInsets.all(64),
            child: Center(child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))),
          )
        else ...[
          _cumulative(d, name, previous),
          _history(d),
          _categories(d, previous),
        ],
      ]),
    );
  }

  Widget _title(String title, String detail) => Row(children: [
        Text(title, style: titleStyle),
        const SizedBox(width: 12),
        Expanded(
          child: Text(detail,
              textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.caption),
        ),
      ]);

  Widget _cumulative(TrendData d, String name, String previous) {
    final c = context.colors;
    final change = d.changeVsPrevious;
    final projected = d.projected;
    final over = d.budget != null && projected != null && projected > d.budget!;
    return FCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(d.title, d.rangeLabel),
        const SizedBox(height: 12),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _figure('已花', formatMoney(d.spent)),
          _figure(
            '比$previous${_ongoing ? '同期' : ''}',
            change == null ? '—' : '${change >= 0 ? '↑' : '↓'} ${(change.abs() * 100).toStringAsFixed(1)}%',
            color: change == null || change == 0 ? null : change > 0 ? c.red : c.accent,
          ),
          if (_ongoing)
            _figure(
              d.mode == TrendMode.month ? '月底预计' : '周末预计',
              projected == null ? '—' : formatMoney(projected, decimals: false),
              color: over ? c.red : null,
            )
          else
            _figure('日均', formatMoney((d.spent / d.days).round())),
        ]),
        const SizedBox(height: 16),
        SizedBox(height: 190, child: CumulativeChart(data: d)),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 4, children: [
          _legend(c.accent, name),
          _legend(c.prev, previous),
          if ((d.budget ?? 0) > 0) _legend(c.orange, '预算节奏', dashed: true),
          if (projected != null) _legend(c.accent.withValues(alpha: 0.6), '按当前速度', dashed: true),
          if ((d.budget ?? 0) < 0)
            Text('可用预算 ${formatMoney(d.budget!)}', style: context.caption.copyWith(color: c.red)),
        ]),
      ]),
    );
  }

  Widget _figure(String label, String value, {Color? color}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: context.caption),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(value,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: color).merge(numStyle)),
          ),
        ]),
      );

  Widget _history(TrendData d) {
    final budget = d.history.map((e) => e.budget).whereType<int>().lastOrNull;
    final month = d.mode == TrendMode.month;
    return FCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _title(month ? '近 6 个月' : '近 8 周',
            budget == null ? '' : month ? '虚线为各月预算' : '虚线为每周预算 ${formatMoney(budget, decimals: false)}'),
        const SizedBox(height: 8),
        SizedBox(height: 150, child: HistoryChart(bars: d.history)),
      ]),
    );
  }

  Widget _categories(TrendData d, String previous) {
    final maxValue = d.categoryChanges.fold<int>(0, (m, c) => math.max(m, c.current));
    return FCard(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: _title('分类', '对比$previous${_ongoing ? '同期' : ''}'),
        ),
        const SizedBox(height: 6),
        if (d.categoryChanges.isEmpty)
          Padding(padding: const EdgeInsets.all(8), child: Text('还没有数据', style: context.caption)),
        for (final change in d.categoryChanges) _category(d, change, maxValue),
      ]),
    );
  }

  Widget _category(TrendData d, CategoryChange change, int maxValue) {
    final c = context.colors;
    final category = widget.state.categoryById(change.categoryId);
    final ratio = change.ratio;
    final (label, color) = ratio == null
        ? (change.current > 0 ? '新增' : '—', c.ink3)
        : (
            '${ratio >= 0 ? '↑' : '↓'}${(ratio.abs() * 100).round()}%',
            ratio == 0 ? c.ink3 : ratio > 0 ? c.red : c.accent
          );
    return InkWell(
      borderRadius: BorderRadius.circular(radiusControl),
      onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SearchPage(
          state: widget.state,
          categoryId: change.categoryId,
          range: (start: d.start, end: d.end),
        ),
      )),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Row(children: [
          CategoryBadge(name: category.name, icon: category.icon, color: category.color, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(
                  child: Text(category.name,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                ),
                Text(formatMoney(change.current), style: const TextStyle(fontSize: 13).merge(numStyle)),
                const SizedBox(width: 10),
                Text(label, style: TextStyle(fontSize: 12, color: color).merge(numStyle)),
              ]),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: maxValue == 0 ? 0 : change.current / maxValue,
                  minHeight: 4,
                  backgroundColor: c.muted,
                  color: readableColor(context, category.color),
                  semanticsLabel: category.name,
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _legend(Color color, String label, {bool dashed = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(size: const Size(14, 3), painter: LegendPainter(color, dashed)),
          const SizedBox(width: 5),
          Text(label, style: context.caption),
        ],
      );
}
