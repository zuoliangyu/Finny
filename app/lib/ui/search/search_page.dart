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
  bool _allTime = false;
  late Future<List<Txn>> _results;

  @override
  void initState() {
    super.initState();
    _results = _search();
  }

  @override
  void dispose() {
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

  void _refresh() {
    setState(() {
      _results = _search();
    });
  }

  Future<void> _edit(Txn txn) async {
    final alerts = await showEntrySheet(context, widget.state, existing: txn);
    if (!mounted || alerts == null) return;
    _refresh();
    if (alerts.isNotEmpty) showSnack(context, alerts.join('；'));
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
      appBar: AppBar(title: Text(id == null ? '查账' : '${widget.state.categoryById(id).name}明细')),
      body: Narrow(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _input,
                autofocus: id == null,
                onChanged: (_) => _refresh(),
                decoration: InputDecoration(
                  hintText: id == null ? '搜索备注、金额或分类' : '搜索备注或金额',
                  fillColor: FinnyColors.card,
                  prefixIcon: const Icon(Icons.search),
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
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(value: false, label: Text(_rangeLabel)),
                  const ButtonSegment(value: true, label: Text('全部时间')),
                ],
                selected: {_allTime},
                showSelectedIcon: false,
                onSelectionChanged: (value) {
                  _allTime = value.first;
                  _refresh();
                },
              ),
              Expanded(
                child: FutureBuilder<List<Txn>>(
                  future: _results,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Center(child: TextButton(onPressed: _refresh, child: const Text('查询失败，点击重试')));
                    }
                    if (!snapshot.hasData) return const SizedBox.shrink();
                    return _list(snapshot.requireData);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _list(List<Txn> txns) {
    final total = txns.fold<int>(0, (sum, t) => sum + t.amount);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
        child: Row(children: [
          Text('${txns.length} 笔', style: const TextStyle(color: FinnyColors.ink2)),
          const Spacer(),
          Text('合计 ¥${formatYuan(total)}',
              style: const TextStyle(fontWeight: FontWeight.w600).merge(numStyle)),
        ]),
      ),
      Expanded(
        child: txns.isEmpty
            ? const Center(child: Text('没有匹配的记录', style: TextStyle(color: FinnyColors.ink2)))
            : FCard(
                padding: EdgeInsets.zero,
                child: ListView.builder(
                  itemCount: txns.length,
                  itemBuilder: (context, index) {
                    final t = txns[index];
                    final c = widget.state.categoryById(t.categoryId);
                    final date = t.time;
                    final hm = '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                    return ListTile(
                      leading: CategoryBadge(name: c.name, icon: c.icon, color: c.color),
                      title: Row(children: [
                        Flexible(child: Text(t.note.isEmpty ? c.name : t.note,
                            maxLines: 1, overflow: TextOverflow.ellipsis)),
                        if (t.classSource.aiChecked) SourceTag(t.classSource.label),
                      ]),
                      subtitle: Text('${date.year}/${date.month}/${date.day} $hm · ${c.name}'),
                      trailing: Text('−¥${formatYuan(t.amount)}', style: numStyle),
                      onTap: () => _edit(t),
                    );
                  },
                ),
              ),
      ),
    ]);
  }
}
