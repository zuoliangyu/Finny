import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/money.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

int? _parseBudget(String value) =>
    value.split('.').first.length > 15 ? null : parseYuan(value);

class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key, required this.state});
  final AppState state;

  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  late final TextEditingController _amount;
  List<BudgetMonth>? _history;
  int? _base;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController();
    _load();
  }

  Future<void> _load({bool resetAmount = true}) async {
    final schedule = await state.repo.budgetSchedule();
    final base = schedule.baseFor(state.currentPeriod.key);
    final history = await state.pastPeriods(schedule: schedule);
    if (!mounted) return;
    setState(() {
      _base = base;
      if (resetAmount) _amount.text = base == null ? '' : formatYuan(base, grouping: false);
      _history = history;
    });
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _saveAmount() async {
    final cents = _parseBudget(_amount.text);
    if (cents == null) {
      showSnack(context, '请填写有效金额');
      return;
    }
    await state.setBudget(cents);
    await _load();
    if (mounted) showSnack(context, '已保存，从${state.currentPeriod.label}开始生效');
  }

  Future<void> _editHistory([BudgetMonth? month]) async {
    final saved = await showPastBudgetDialog(context, state,
        month: month, history: _history!, currentBase: _base);
    if (saved && mounted) await _load(resetAmount: false);
  }

  Future<void> _pickStartDay() async {
    final day = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('每月起始日'),
        content: SizedBox(
          width: 320,
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var d = 1; d <= 28; d++)
                SizedBox(
                  width: 38,
                  height: 38,
                  child: TextButton(
                    style: TextButton.styleFrom(
                      padding: EdgeInsets.zero,
                      backgroundColor: d == state.settings.startDay ? FinnyColors.greenSoft : null,
                    ),
                    onPressed: () => Navigator.pop(context, d),
                    child: Text('$d'),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (day == null) return;
    await state.updateSettings(state.settings.copyWith(startDay: day));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final s = state.settings;
        final previous = _history?.firstOrNull;
        final carry = s.rollover && _base != null && previous != null
            ? BudgetCalculator.carryOver(previousBudget: previous.budget, previousSpent: previous.spent)
            : 0;
        return Scaffold(
          appBar: AppBar(title: const Text('月预算')),
          body: Narrow(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
              children: [
                FCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('每月预算', style: TextStyle(fontSize: 13, color: FinnyColors.ink2)),
                      Row(
                        children: [
                          const Text('¥', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                          Expanded(
                            child: TextField(
                              controller: _amount,
                              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                              onSubmitted: (_) => _saveAmount(),
                              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w700).merge(numStyle),
                              decoration: const InputDecoration(
                                hintText: '3000',
                                filled: false,
                                border: InputBorder.none,
                              ),
                            ),
                          ),
                          FilledButton(
                            onPressed: _saveAmount,
                            style: FilledButton.styleFrom(backgroundColor: FinnyColors.green),
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                      Text(
                        '修改后从${state.currentPeriod.historyLabel}开始生效，以前的月份保持原预算',
                        style: const TextStyle(fontSize: 12, color: FinnyColors.ink3),
                      ),
                      if (carry != 0) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${carry > 0 ? '累计结余 +' : '累计超支 −'}¥${formatYuan(carry.abs())}'
                          '，本月可用预算 ¥${formatYuan(_base! + carry)}',
                          style: TextStyle(fontSize: 13, color: carry > 0 ? FinnyColors.green : FinnyColors.red),
                        ),
                      ],
                    ],
                  ),
                ),
                _groupTitle('规则'),
                FCard(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  child: Column(
                    children: [
                      _row('每月起始日', trailing: Text('${s.startDay} 号 ›', style: const TextStyle(color: FinnyColors.ink2)), onTap: _pickStartDay),
                      const Divider(),
                      _switch('用到 80% 时提醒', s.alertAt80, (v) => state.updateSettings(s.copyWith(alertAt80: v))),
                      const Divider(),
                      _switch('每日超支提醒', s.alertDailyOver, (v) => state.updateSettings(s.copyWith(alertDailyOver: v))),
                      const Divider(),
                      _switch('结余与超支累计顺延', s.rollover, (v) async {
                        await state.updateSettings(s.copyWith(rollover: v));
                        await _load(resetAmount: false);
                      }),
                    ],
                  ),
                ),
                Row(children: [
                  Expanded(child: _groupTitle('往月')),
                  if (_history?.isNotEmpty == true)
                    TextButton(onPressed: () => _editHistory(), child: const Text('批量设置')),
                ]),
                FCard(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
                  child: _historyList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _historyList() {
    final h = _history;
    if (h == null) return const Padding(padding: EdgeInsets.all(16), child: LinearProgressIndicator());
    if (h.isEmpty) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Text('还没有往月记录', style: TextStyle(color: FinnyColors.ink3)),
      );
    }
    return Column(
      children: [
        for (var i = 0; i < h.length; i++) ...[
          if (i > 0) const Divider(),
          _historyRow(h[i]),
        ],
      ],
    );
  }

  Widget _historyRow(BudgetMonth month) => InkWell(
        onTap: () => _editHistory(month),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(month.period.historyLabel, style: const TextStyle(fontSize: 14))),
                  Flexible(child: _diff(month.spent, month.budget)),
                ]),
                const SizedBox(height: 4),
                Text(
                  '支出 ¥${formatYuan(month.spent)}${month.budget == null ? '' : '  /  可用预算 ¥${formatYuan(month.budget!)}'}',
                  style: const TextStyle(fontSize: 12, color: FinnyColors.ink2).merge(numStyle),
                ),
              ],
            )),
            const SizedBox(width: 12),
            const Icon(Icons.edit_outlined, size: 16, color: FinnyColors.ink3),
          ]),
        ),
      );

  Widget _diff(int spent, int? budget) {
    if (budget == null) {
      return const Text('未设预算', textAlign: TextAlign.right, style: TextStyle(fontSize: 13, color: FinnyColors.ink3));
    }
    final left = budget - spent;
    return Text(
      left >= 0 ? '结余 ${formatYuan(left)}' : '超支 ${formatYuan(-left)}',
      textAlign: TextAlign.right,
      style: TextStyle(fontSize: 13, color: left >= 0 ? FinnyColors.green : FinnyColors.red).merge(numStyle),
    );
  }

  Widget _groupTitle(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
        child: Text(text, style: const TextStyle(fontSize: 13, color: FinnyColors.ink3)),
      );

  Widget _row(String label, {required Widget trailing, VoidCallback? onTap}) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14),
          child: Row(children: [Expanded(child: Text(label, style: const TextStyle(fontSize: 15))), trailing]),
        ),
      );

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
            Switch(value: value, onChanged: onChanged, activeThumbColor: Colors.white, activeTrackColor: FinnyColors.green),
          ],
        ),
      );
}

Future<bool> showPastBudgetDialog(BuildContext context, AppState state, {
  BudgetMonth? month,
  List<BudgetMonth> history = const [],
  int? currentBase,
}) async {
  final count = await showDialog<int>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _PastBudgetDialog(
      state: state,
      months: month == null ? history.reversed.toList() : [month],
      batch: month == null,
      initial: month == null ? currentBase : month.base,
    ),
  );
  if (count == null || !context.mounted) return false;
  showSnack(context, month == null ? '已补录 $count 个月的预算' : '已保存${month.period.historyLabel}的预算');
  return true;
}

class _PastBudgetDialog extends StatefulWidget {
  const _PastBudgetDialog({required this.state, required this.months, required this.batch, this.initial});
  final AppState state;
  final List<BudgetMonth> months;
  final bool batch;
  final int? initial;

  @override
  State<_PastBudgetDialog> createState() => _PastBudgetDialogState();
}

class _PastBudgetDialogState extends State<_PastBudgetDialog> {
  late final _amount = TextEditingController(
    text: widget.initial == null ? '' : formatYuan(widget.initial!, grouping: false),
  );
  int _first = 0;
  late int _last = widget.months.length - 1;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final cents = _parseBudget(_amount.text);
    if (cents == null) {
      setState(() => _error = '请输入有效金额，最多两位小数');
      return;
    }
    setState(() => _saving = true);
    try {
      final count = await widget.state.setPastBudgets(
        widget.months[_first].period, widget.months[_last].period, cents, onlyMissing: widget.batch,
      );
      if (mounted) Navigator.pop(context, count);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败，请重新打开并核对预算周期';
      });
    }
  }

  Widget _picker(bool start) => InputDecorator(
    decoration: InputDecoration(labelText: start ? '开始月份' : '结束月份'),
    child: DropdownButtonHideUnderline(child: DropdownButton<int>(
      value: start ? _first : _last,
      isDense: true,
      isExpanded: true,
      menuMaxHeight: 320,
      items: [
        for (var i = 0; i < widget.months.length; i++)
          DropdownMenuItem(value: i, child: Text(widget.months[i].period.historyLabel,
              style: const TextStyle(fontSize: 14), overflow: TextOverflow.ellipsis)),
      ],
      onChanged: _saving ? null : (index) {
        if (index == null) return;
        setState(() {
          if (start || index < _first) _first = index;
          if (!start || index > _last) _last = index;
        });
      },
    )),
  );

  @override
  Widget build(BuildContext context) {
    final batch = widget.batch;
    final missing = widget.months.getRange(_first, _last + 1).where((m) => m.base == null).length;
    final kept = _last - _first + 1 - missing;
    const hint = TextStyle(fontSize: 13, color: FinnyColors.ink2);
    return AlertDialog(
      scrollable: true,
      title: Text(batch ? '批量设置往月预算' : widget.months.single.period.historyLabel),
      content: SizedBox(width: 320, child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (batch) ...[
            _picker(true),
            const SizedBox(height: 12),
            _picker(false),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _amount,
            enabled: !_saving,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: '基础预算（元）', errorText: _error, errorMaxLines: 2),
          ),
          const SizedBox(height: 12),
          Text(batch ? '只补未设预算的 $missing 个月，保留已有或沿用预算的 $kept 个月。' : '只修改该月的基础预算。', style: hint),
          if (widget.state.settings.rollover)
            const Text('已开启累计顺延，后续月份的可用预算会随之重算。', style: hint),
        ],
      )),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: _saving || (batch && missing == 0) ? null : _save,
          child: Text(batch ? '补录 $missing 个月' : '保存'),
        ),
      ],
    );
  }
}
