import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/entry/entry_sheet.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.state, this.range, this.categoryId});

  final AppState state;
  final ({DateTime start, DateTime end})? range;
  final int? categoryId;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _input = TextEditingController();
  bool _allTime = false, _byAmount = false;
  late Future<List<Txn>> _results;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _results = _search();
    // 编辑、删除和撤销后都重新查询。
    widget.state.addListener(_refresh);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.state.removeListener(_refresh);
    _input.dispose();
    super.dispose();
  }

  Future<List<Txn>> _search() {
    final period = widget.state.selectedPeriod;
    return widget.state.repo.searchTxns(
      query: _input.text,
      range: _allTime ? null : widget.range ?? (start: period.start, end: period.end),
      categoryId: widget.categoryId,
    );
  }

  /// 输入法拼写阶段每个字母都会触发 onChanged，稍等一下再查库。
  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _refresh);
  }

  void _refresh() {
    _debounce?.cancel();
    setState(() {
      _results = _search();
    });
  }

  void _setAllTime(bool value) {
    _allTime = value;
    _refresh();
  }

  String get _rangeLabel {
    final range = widget.range;
    if (range == null) return widget.state.selectedPeriod.label;
    final start = range.start;
    final last = DateTime(range.end.year, range.end.month, range.end.day - 1);
    return '${start.month}/${start.day} – ${last.month}/${last.day}';
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.categoryId;
    return Scaffold(
      appBar: AppBar(title: Text(id == null ? '查账' : widget.state.categoryById(id).name)),
      body: LayoutBuilder(builder: (context, box) {
        final side = math.max(16.0, (box.maxWidth - 640) / 2);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(side, 8, side, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(
                controller: _input,
                autofocus: id == null,
                onChanged: _onChanged,
                decoration: InputDecoration(
                  hintText: id == null ? '搜索备注、金额或分类' : '搜索备注或金额',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  suffixIcon: _input.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () {
                            _input.clear();
                            _refresh();
                          },
                        ),
                ),
              ),
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(_rangeLabel, overflow: TextOverflow.ellipsis)),
                  const ButtonSegment(value: true, label: Text('全部时间')),
                ],
                selected: {_allTime},
                showSelectedIcon: false,
                onSelectionChanged: (value) => _setAllTime(value.first),
              ),
            ]),
          ),
          Expanded(
            child: FutureBuilder<List<Txn>>(
              future: _results,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: TextButton(onPressed: _refresh, child: const Text('查询失败，点击重试')));
                }
                if (!snapshot.hasData) return const SizedBox.shrink();
                return _list(snapshot.requireData, side);
              },
            ),
          ),
        ]);
      }),
    );
  }

  Widget _list(List<Txn> found, double side) {
    if (found.isEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('没有匹配的记录', style: TextStyle(color: context.colors.ink2)),
          if (!_allTime) TextButton(onPressed: () => _setAllTime(true), child: const Text('搜索全部时间')),
        ]),
      );
    }
    final txns = _byAmount ? ([...found]..sort((a, b) => b.amount.compareTo(a.amount))) : found;
    final total = txns.fold<int>(0, (sum, t) => sum + t.amount);
    return Column(children: [
      Padding(
        padding: EdgeInsets.fromLTRB(side + 8, 8, side, 4),
        child: Row(children: [
          Expanded(
            child: Text('${txns.length} 笔 · 合计 ${formatMoney(total)}',
                style: TextStyle(fontSize: 13, color: context.colors.ink2).merge(numStyle)),
          ),
          TextButton.icon(
            onPressed: () => setState(() => _byAmount = !_byAmount),
            icon: const Icon(Icons.swap_vert, size: 16),
            label: Text(_byAmount ? '金额最高' : '最新'),
          ),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(side, 0, side, 24 + MediaQuery.viewPaddingOf(context).bottom),
          itemCount: txns.length,
          itemBuilder: (context, i) => TxnRow(
            txn: txns[i],
            category: widget.state.categoryById(txns[i].categoryId),
            showDate: true,
            onTap: () => openEntry(context, widget.state, existing: txns[i]),
          ),
        ),
      ),
    ]);
  }
}
