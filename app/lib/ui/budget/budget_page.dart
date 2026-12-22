import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/money.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key, required this.state});
  final AppState state;

  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  late final TextEditingController _amount;
  List<BudgetMonth>? _history;
  bool _failed = false;
  int? _base;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController();
    _load();
  }

  Future<void> _load({bool resetAmount = true}) async {
    try {
      final schedule = await state.repo.budgetSchedule();
      final base = schedule.baseFor(state.currentPeriod.key);
      final history = await state.pastPeriods(schedule: schedule);
      if (!mounted) return;
      setState(() {
        _failed = false;
        _base = base;
        if (resetAmount) _amount.text = base == null ? '' : formatYuan(base, grouping: false);
        _history = history;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _saveAmount() async {
    final cents = parseYuan(_amount.text);
    if (cents == null) {
      showSnack(context, '请填写有效金额');
      return;
    }
    try {
      await state.setBudget(cents);
    } catch (_) {
      if (mounted) showSnack(context, '保存失败，请检查可用空间后重试');
      return;
    }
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
                      backgroundColor: d == state.settings.startDay ? context.colors.accentSoft : null,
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
          body: PageList(children: [
            FCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('每月预算', style: TextStyle(fontSize: 13, color: context.colors.ink3)),
                  Row(children: [
                    Text('¥', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w600, color: context.colors.ink3)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: _amount,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                        onSubmitted: (_) => _saveAmount(),
                        style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w600).merge(numStyle),
                        decoration: plainInput.copyWith(hintText: '3000'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(onPressed: _saveAmount, child: const Text('保存')),
                  ]),
                  Text('从${state.currentPeriod.historyLabel}开始生效，以前的月份不变', style: context.caption),
                  if (carry != 0)
                    Text(
                      '${carry > 0 ? '累计结余 ' : '累计超支 '}${formatMoney(carry.abs())}'
                      '，本月可用预算 ${formatMoney(_base! + carry)}',
                      style: context.caption.copyWith(color: carry > 0 ? context.colors.accent : context.colors.red),
                    ),
                ],
              ),
            ),
            const SectionTitle('规则'),
            RowGroup(children: [
              ListTile(
                title: const Text('每月起始日'),
                trailing: Text('${s.startDay} 号', style: TextStyle(fontSize: 13, color: context.colors.ink3)),
                onTap: _pickStartDay,
              ),
              _switch('用到 80% 时提醒', s.alertAt80, (v) => state.updateSettings(s.copyWith(alertAt80: v))),
              _switch('每日超支提醒', s.alertDailyOver, (v) => state.updateSettings(s.copyWith(alertDailyOver: v))),
              _switch('结余与超支累计顺延', s.rollover, (v) async {
                await state.updateSettings(s.copyWith(rollover: v));
                await _load(resetAmount: false);
              }),
            ]),
            SectionTitle(
              '往月',
              trailing: _history?.isNotEmpty == true
                  ? TextButton(onPressed: () => _editHistory(), child: const Text('批量设置'))
                  : null,
            ),
            _historyList(),
          ]),
        );
      },
    );
  }

  Widget _historyList() {
    final h = _history;
    if (_failed) return TextButton(onPressed: _load, child: const Text('加载失败，点击重试'));
    if (h == null) return const LinearProgressIndicator();
    if (h.isEmpty) return Text('还没有往月记录', style: context.caption);
    return RowGroup(children: [for (final month in h) _historyRow(month)]);
  }

  Widget _historyRow(BudgetMonth month) {
    final budget = month.budget;
    final left = budget == null ? null : budget - month.spent;
    return ListTile(
      onTap: () => _editHistory(month),
      title: Text(month.period.historyLabel),
      subtitle: Text(
        '支出 ${formatMoney(month.spent)}${budget == null ? '' : ' / 预算 ${formatMoney(budget)}'}',
        style: context.caption.merge(numStyle),
      ),
      trailing: Text(
        left == null ? '未设预算' : '${left < 0 ? '超支' : '结余'} ${formatMoney(left.abs())}',
        style: TextStyle(fontSize: 13, color: (left ?? 0) < 0 ? context.colors.red : context.colors.ink3)
            .merge(numStyle),
      ),
    );
  }

  Widget _switch(String label, bool value, ValueChanged<bool> onChanged) =>
      SwitchListTile(title: Text(label), value: value, onChanged: onChanged);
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
    final cents = parseYuan(_amount.text);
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
    final hint = context.caption;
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
            Text('已开启累计顺延，后续月份的可用预算会随之重算。', style: hint),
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
