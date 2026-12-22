import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/subscriptions/subscription_calendar.dart';
import 'package:finny/ui/subscriptions/subscription_sheet.dart';
import 'package:finny/ui/subscriptions/subscription_widgets.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 手机和桌面共用一份列表，宽屏右侧多一个扣款日历。
class SubscriptionListPage extends StatefulWidget {
  const SubscriptionListPage({super.key, required this.state});
  final AppState state;

  @override
  State<SubscriptionListPage> createState() => _SubscriptionListPageState();
}

class _SubscriptionListPageState extends State<SubscriptionListPage> {
  bool _showStopped = false;

  AppState get state => widget.state;

  Future<void> _edit([Subscription? s]) => openSubscription(context, state, s);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final wide = isWideWindows(context);
          return Scaffold(
            appBar: AppBar(
              title: const Text('订阅'),
              actions: [
                if (!state.viewingCurrent)
                  TextButton(
                    onPressed: () => state.selectPeriod(state.currentPeriod),
                    child: const Text('回到本期'),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 16),
                  child: FilledButton(onPressed: _edit, child: const Text('添加订阅')),
                ),
              ],
            ),
            body: PageList(
              maxWidth: wide ? 1120 : 640,
              children: state.subscriptions.isEmpty
                  ? [_empty()]
                  : [
                      _stats(),
                      if (wide)
                        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Expanded(
                            flex: 7,
                            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: _groups()),
                          ),
                          const SizedBox(width: 24),
                          Expanded(flex: 4, child: SubscriptionCalendar(state: state)),
                        ])
                      else
                        ..._groups(),
                    ],
            ),
          );
        },
      );

  Widget _empty() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 96),
        child: Column(children: [
          const Text('还没有订阅', style: titleStyle),
          const SizedBox(height: 4),
          Text('添加后会在扣款前提醒，并从预算里预留', style: context.caption),
        ]),
      );

  Widget _stats() {
    final cost = state.recurringCost;
    final pending = state.subscriptionSummary;
    final paid = state.txns.where((t) => t.origin == EntryOrigin.subscription);
    final remaining = state.status?.remaining;
    final left = remaining == null ? null : remaining - pending.cents;
    final stats = [
      ('每月约', formatMoney(cost.monthly),
          '每年约 ${formatMoney(cost.yearly, decimals: false)}'
              '${cost.foreignCount == 0 ? '' : ' · 另有外币 ${cost.foreignCount} 项'}'),
      ('本期待扣', formatMoney(pending.cents),
          '${pending.count} 笔${pending.foreignCount == 0 ? '' : ' · 另有外币 ${pending.foreignCount} 笔'}'),
      ('本期已付', formatMoney(paid.fold(0, (sum, t) => sum + t.amount)), '${paid.length} 笔已入账'),
      ('预留后可用', left == null ? '—' : formatMoney(left), left == null ? '未设置预算' : '预算剩余减去待扣'),
    ];
    return FCard(
      child: LayoutBuilder(builder: (context, box) {
        final columns = box.maxWidth >= 600 ? 4 : 2;
        const gap = 16.0;
        return Wrap(spacing: gap, runSpacing: 16, children: [
          for (final (label, value, caption) in stats)
            SizedBox(
              width: ((box.maxWidth - gap * (columns - 1)) / columns).floorToDouble(),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: TextStyle(fontSize: 13, color: context.colors.ink3)),
                const SizedBox(height: 2),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(value,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w600,
                        color: label == '预留后可用' && (left ?? 0) < 0 ? context.colors.red : null,
                      ).merge(numStyle)),
                ),
                Text(caption, style: context.caption),
              ]),
            ),
        ]);
      }),
    );
  }

  List<Widget> _groups() {
    final today = dateOnly(state.clock());
    final all = state.subscriptions;
    final due = all.where((s) => s.isActive && !s.nextDue.isAfter(today)).toList();
    final active = all.where((s) => s.isActive && s.nextDue.isAfter(today)).toList();
    final paused = all.where((s) => s.status == SubStatus.paused).toList();
    final stopped = all.where((s) => s.status == SubStatus.cancelled).toList();
    return [
      for (final (title, items) in [('待确认', due), ('订阅中', active), ('已暂停', paused)])
        if (items.isNotEmpty) ...[
          SectionTitle('$title ${items.length}'),
          RowGroup(children: [for (final s in items) _row(s, today)]),
        ],
      if (stopped.isNotEmpty) ...[
        SectionTitle(
          '已停用 ${stopped.length}',
          trailing: TextButton(
            onPressed: () => setState(() => _showStopped = !_showStopped),
            child: Text(_showStopped ? '收起' : '展开'),
          ),
        ),
        if (_showStopped) RowGroup(children: [for (final s in stopped) _row(s, today)]),
      ],
    ];
  }

  Widget _row(Subscription s, DateTime today) {
    final c = context.colors;
    final due = s.isActive && !s.nextDue.isAfter(today);
    final monthly = s.cycleUnit == CycleUnit.month && s.cycleEvery == 1;
    final date = s.nextDue;
    return InkWell(
      onTap: () => _edit(s),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            SubscriptionIcon(sub: s),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                Text(subscriptionStatus(s, today),
                    style: context.caption.copyWith(color: due ? c.orangeText : null)),
              ]),
            ),
            const SizedBox(width: 12),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(subscriptionPrice(s),
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600).merge(numStyle)),
              Text(
                monthly || s.currency != 'CNY'
                    ? s.cycleLabel
                    : '${s.cycleLabel} · 约 ${formatMoney(s.monthlyCents.round())}/月',
                style: context.caption.merge(numStyle),
              ),
            ]),
          ]),
          if (due)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  if (s.hasBacklog(today)) Text('${date.month}月${date.day}日起有多期待处理', style: context.caption),
                  TextButton(onPressed: () => _settle(s, skip: true), child: const Text('跳过本期')),
                  OutlinedButton(onPressed: () => _settle(s), child: const Text('已扣款')),
                ],
              ),
            ),
        ]),
      ),
    );
  }

  Future<void> _settle(Subscription s, {bool skip = false}) async {
    final date = s.nextDue;
    final foreign = s.currency != 'CNY';
    int? amount = foreign ? null : s.amountCents;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: Text(skip ? '跳过本期？' : '确认扣款'),
          scrollable: true,
          content: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${s.name} · ${subscriptionPrice(s)}'),
            Text('${date.year}年${date.month}月${date.day}日${skip ? '不记账，直接进入下一期' : '计入支出'}'),
            if (!skip) ...[
              const SizedBox(height: 16),
              TextFormField(
                autofocus: true,
                initialValue: foreign ? null : formatYuan(s.amountCents, grouping: false),
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: '实付人民币（元）'),
                onChanged: (value) => update(() => amount = parseYuan(value)),
                onFieldSubmitted: (_) {
                  if ((amount ?? 0) > 0) Navigator.pop(context, true);
                },
              ),
            ],
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
            FilledButton(
              onPressed: skip || (amount ?? 0) > 0 ? () => Navigator.pop(context, true) : null,
              child: Text(skip ? '确认跳过' : '确认入账'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await state.settleSubscription(s, skip: skip, paidCents: skip ? null : amount);
    } catch (_) {
      if (mounted) showSnack(context, '处理失败，请刷新后核对本期账单');
    }
  }
}
