import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/subscriptions/subscription_deck.dart';
import 'package:finny/ui/subscriptions/subscription_sheet.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

part 'subscription_desktop.dart';

class SubscriptionListPage extends StatelessWidget {
  const SubscriptionListPage({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final subs = state.subscriptions;
        final today = state.clock();
        if (isWideWindows(context)) return _DesktopSubscriptions(page: this);
        return Scaffold(
          appBar: AppBar(title: const Text('订阅管理')),
          floatingActionButton: FloatingActionButton.extended(
            backgroundColor: FinnyColors.green,
            foregroundColor: Colors.white,
            onPressed: () => _edit(context, null),
            icon: const Icon(Icons.add),
            label: const Text('添加订阅'),
          ),
          body: Narrow(
            child: subs.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(40),
                      child: Text('还没有订阅。点右下角 + 添加第一个。',
                          style: TextStyle(color: FinnyColors.ink3), textAlign: TextAlign.center),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 90),
                    children: [
                      SubscriptionDeck(state: state),
                      if (state.viewingCurrent) _schedule(),
                      for (final s in subs) _row(context, s, today),
                    ],
                  ),
          ),
        );
      },
    );
  }

  Widget _schedule() {
    final charges = state.pendingCharges;
    if (charges.isEmpty) return const SizedBox.shrink();
    return FCard(
      padding: EdgeInsets.zero,
      child: ExpansionTile(
        title: Text('本期待扣 · ${charges.length} 笔',
            style: const TextStyle(fontSize: 14)),
        children: [
          for (final charge in charges)
            ListTile(
              dense: true,
              leading: Text('${charge.due.month}/${charge.due.day}'),
              title: Text(charge.subscription.name),
              trailing: Text(_price(charge.subscription)),
            ),
        ],
      ),
    );
  }

  String _price(Subscription s) =>
      '${s.currency == 'CNY' ? '¥' : '${s.currency} '}${formatYuan(s.amountCents)}';

  Widget _row(BuildContext context, Subscription s, DateTime today) {
    final due = s.isActive && s.daysUntilDue(today) <= 0;
    final date = s.nextDue;
    return FCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Column(children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          onTap: () => _edit(context, s),
          leading: SubscriptionIcon(sub: s, size: 42),
          title: Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${s.cycleLabel} · ${s.isActive ? _dueLabel(s, today) : '已暂停'}'),
          trailing: Text(_price(s), style: numStyle.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (due) ...[
          const Divider(height: 1),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              Text('${date.year}/${date.month}/${date.day}${s.hasBacklog(today) ? ' 起有多期待处理' : ' 待确认'}',
                  style: const TextStyle(fontSize: 12, color: FinnyColors.orangeText)),
              TextButton(onPressed: () => _settle(context, s, skip: true),
                  child: const Text('跳过本期')),
              FilledButton(onPressed: () => _settle(context, s),
                  child: const Text('已扣款')),
            ]),
          ),
        ],
      ]),
    );
  }

  Future<void> _settle(BuildContext context, Subscription s, {bool skip = false}) async {
    final date = s.nextDue;
    final foreign = s.currency != 'CNY';
    int? amount = foreign ? null : s.amountCents;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) {
        return AlertDialog(
          title: Text(skip ? '跳过本期？' : '确认扣款'),
          scrollable: true,
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${s.name} · ${_price(s)}'),
              Text('${date.year}年${date.month}月${date.day}日${skip ? '不记账，直接进入下一期' : '计入支出'}'),
              if (!skip && foreign) ...[
                const SizedBox(height: 12),
                TextField(
                  autofocus: true,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: '实付人民币（元）'),
                  onChanged: (value) => update(() => amount = parseYuan(value)),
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
        );
      }),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await state.settleSubscription(s, skip: skip, paidCents: skip ? null : amount);
    } catch (_) {
      if (context.mounted) showSnack(context, '处理失败，请刷新后核对本期账单');
    }
  }

  String _dueLabel(Subscription s, DateTime today) {
    final days = s.daysUntilDue(today);
    if (days < 0) return '已逾期 ${-days} 天';
    if (days == 0) return '今天到期';
    if (days == 1) return '明天到期';
    if (days <= 7) return '$days 天后';
    return '${s.nextDue.month}月${s.nextDue.day}日';
  }

  Future<void> _edit(BuildContext context, Subscription? s) async {
    if (isWideWindows(context)) {
      await SubscriptionSheet.showDesktop(context, state, s);
      return;
    }
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: FinnyColors.card,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      builder: (_) => SubscriptionSheet(state: state, existing: s),
    );
  }
}
