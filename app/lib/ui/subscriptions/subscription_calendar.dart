import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/subscriptions/subscription_widgets.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 所选预算周期内的已付和待扣日期，点某天查看当天明细。
class SubscriptionCalendar extends StatefulWidget {
  const SubscriptionCalendar({super.key, required this.state});
  final AppState state;

  @override
  State<SubscriptionCalendar> createState() => _SubscriptionCalendarState();
}

class _SubscriptionCalendarState extends State<SubscriptionCalendar> {
  DateTime? _selected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = widget.state;
    final period = state.selectedPeriod;
    final today = dateOnly(state.clock());
    final day = _selected != null && period.contains(_selected!) ? _selected : null;
    final events = [
      for (final t in state.txns)
        if (t.origin == EntryOrigin.subscription)
          (date: dateOnly(t.time), title: t.note, amount: formatMoney(t.amount), paid: true),
      for (final charge in state.pendingCharges)
        (date: charge.due, title: charge.subscription.name, amount: subscriptionPrice(charge.subscription), paid: false),
    ];
    final offset = period.start.weekday - 1;
    final visible = events.where((e) => e.date == day).toList();

    Widget cell(DateTime d) {
      final chosen = d == day;
      return Semantics(
        button: true,
        selected: chosen,
        child: InkWell(
          borderRadius: BorderRadius.circular(radiusTag),
          onTap: () => setState(() => _selected = chosen ? null : d),
          child: Container(
            height: 40,
            decoration: BoxDecoration(
              color: chosen ? c.accentSoft : d == today ? c.muted : null,
              borderRadius: BorderRadius.circular(radiusTag),
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('${d.day}',
                  style: TextStyle(fontSize: 13, height: 1.3, fontWeight: d == today ? FontWeight.w600 : null)
                      .merge(numStyle)),
              const SizedBox(height: 3),
              SizedBox(
                height: 5,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (events.any((e) => e.date == d && e.paid)) _dot(c.accent),
                  if (events.any((e) => e.date == d && !e.paid)) _dot(c.orange),
                ]),
              ),
            ]),
          ),
        ),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(
        '扣款日历',
        trailing: Row(children: [
          _dot(c.accent),
          Text(' 已付   ', style: context.caption),
          _dot(c.orange),
          Text(' 待扣', style: context.caption),
        ]),
      ),
      FCard(
        padding: const EdgeInsets.all(12),
        child: Column(children: [
          Row(children: [
            for (final name in weekdayNames)
              Expanded(child: Text(name, textAlign: TextAlign.center, style: context.caption)),
          ]),
          const SizedBox(height: 4),
          for (var row = 0; row < offset + period.days; row += 7)
            Row(children: [
              for (var i = row - offset; i < row + 7 - offset; i++)
                Expanded(child: i < 0 || i >= period.days ? const SizedBox.shrink() : cell(period.dayAt(i))),
            ]),
          if (day != null) ...[
            const SizedBox(height: 8),
            const Divider(),
            const SizedBox(height: 8),
            if (visible.isEmpty) Text('${day.month}月${day.day}日没有扣款', style: context.caption),
            for (final e in visible)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                child: Row(children: [
                  _dot(e.paid ? c.accent : c.orange),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(e.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
                  ),
                  Text(e.amount, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600).merge(numStyle)),
                ]),
              ),
          ],
        ]),
      ),
    ]);
  }

  Widget _dot(Color color) => Container(
        width: 5,
        height: 5,
        margin: const EdgeInsets.symmetric(horizontal: 1),
        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
      );
}
