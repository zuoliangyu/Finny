import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../core/period.dart';
import '../state/app_state.dart';
import 'theme.dart';

class BudgetPage extends StatefulWidget {
  const BudgetPage({super.key, required this.state});
  final AppState state;

  @override
  State<BudgetPage> createState() => _BudgetPageState();
}

class _BudgetPageState extends State<BudgetPage> {
  late final TextEditingController _amount;
  List<({Period period, int spent, int? budget})>? _history;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController();
    _load();
  }

  Future<void> _load() async {
    final base = await state.repo.budgetFor(state.currentPeriod.key);
    final history = await state.pastPeriods();
    if (!mounted) return;
    setState(() {
      _amount.text = base == null ? '' : formatYuan(base, grouping: false);
      _history = history;
    });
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
    await state.setBudget(cents);
    if (mounted) showSnack(context, '已保存，从${state.currentPeriod.label}开始生效');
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
                        '修改后从${state.currentPeriod.label}开始生效，以前的月份保持原预算'
                        '${state.carry > 0 ? '。本月另有上月顺延 ¥${formatYuan(state.carry)}' : ''}',
                        style: const TextStyle(fontSize: 12, color: FinnyColors.ink3),
                      ),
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
                      _switch('结余顺延到下月', s.rollover, (v) async {
                        await state.updateSettings(s.copyWith(rollover: v));
                        await _load();
                      }),
                    ],
                  ),
                ),
                _groupTitle('往月'),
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
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Row(
              children: [
                Expanded(child: Text(h[i].period.label, style: const TextStyle(fontSize: 14))),
                Text(
                  '¥${formatYuan(h[i].spent)}${h[i].budget == null ? '' : ' / ${formatYuan(h[i].budget!, decimals: false)}'}',
                  style: const TextStyle(fontSize: 14, color: FinnyColors.ink2).merge(numStyle),
                ),
                const SizedBox(width: 12),
                SizedBox(width: 92, child: _diff(h[i].spent, h[i].budget)),
              ],
            ),
          ),
        ],
      ],
    );
  }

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
