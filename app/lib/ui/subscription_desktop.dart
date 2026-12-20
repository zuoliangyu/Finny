part of 'subscription_page.dart';

enum _Filter { all, due, paused }

class _DesktopSubscriptions extends StatefulWidget {
  const _DesktopSubscriptions({required this.page});

  final SubscriptionListPage page;

  @override
  State<_DesktopSubscriptions> createState() => _DesktopSubscriptionsState();
}

class _DesktopSubscriptionsState extends State<_DesktopSubscriptions> {
  _Filter _filter = _Filter.all;
  String _query = '';
  DateTime? _selectedDay;

  SubscriptionListPage get page => widget.page;
  AppState get state => page.state;

  @override
  Widget build(BuildContext context) {
    final today = dateOnly(state.clock());
    final period = state.selectedPeriod;
    final all = state.subscriptions;
    final active = all.where((s) => s.isActive).length;
    final paid = state.txns.where((t) => t.origin == EntryOrigin.subscription).toList();
    final paidCents = paid.fold<int>(0, (sum, t) => sum + t.amount);
    final reserve = state.subscriptionSummary;
    final remaining = state.status?.remaining;
    final charges = state.pendingCharges;
    final items = all.where((s) {
      if (_filter == _Filter.due && (!s.isActive || s.nextDue.isAfter(today))) return false;
      if (_filter == _Filter.paused && s.status != SubStatus.paused) return false;
      return s.name.toLowerCase().contains(_query);
    }).toList();

    return Scaffold(
      body: Narrow(
        maxWidth: 1320,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 16, 26, 8),
          child: Column(children: [
            Row(children: [
              const BackButton(),
              const SizedBox(width: 6),
              const Text('订阅管理', style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700)),
              const SizedBox(width: 16),
              Text(period.label, style: const TextStyle(color: FinnyColors.ink2)),
              if (!state.viewingCurrent)
                TextButton(onPressed: () => state.selectPeriod(state.currentPeriod),
                    child: const Text('回到本期')),
              const Spacer(),
              FilledButton.icon(
                onPressed: () => page._edit(context, null),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('添加订阅'),
              ),
            ]),
            const SizedBox(height: 16),
            Expanded(
              child: ListView(
                children: [
                  FCard(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                    child: Row(children: [
                      _metric('订阅已付', '¥${formatYuan(paidCents)}', '${paid.length} 笔已记入账本'),
                      _metric('订阅待扣', '¥${formatYuan(reserve.cents)}',
                          reserve.foreignCount == 0 ? '${reserve.count} 笔待扣' : '另有外币 ${reserve.foreignCount} 笔'),
                      _metric('预留后可用', remaining == null ? '—' : '¥${formatYuan(remaining - reserve.cents)}',
                          remaining == null ? '未设置预算' : '预算剩余减去人民币待扣',
                          color: remaining != null && remaining < reserve.cents ? FinnyColors.red : FinnyColors.green),
                      _metric('订阅中', '$active 项', '已暂停 ${all.where((s) => s.status == SubStatus.paused).length} 项'),
                    ]),
                  ),
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(
                      flex: 7,
                      child: FCard(
                        padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
                        child: Column(children: [
                          Row(children: [
                            const Text('订阅列表', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                            const Spacer(),
                            SizedBox(
                              width: 188,
                              child: TextField(
                                decoration: const InputDecoration(
                                  hintText: '搜索订阅',
                                  prefixIcon: Icon(Icons.search, size: 19),
                                  constraints: BoxConstraints(maxHeight: 40),
                                ),
                                onChanged: (v) => setState(() => _query = v.trim().toLowerCase()),
                              ),
                            ),
                          ]),
                          const SizedBox(height: 8),
                          Row(children: [
                            for (final (filter, label) in const [
                              (_Filter.all, '全部'), (_Filter.due, '待确认'), (_Filter.paused, '已暂停')
                            ])
                              TextButton(
                                onPressed: () => setState(() => _filter = filter),
                                style: TextButton.styleFrom(
                                  foregroundColor: filter == _filter ? FinnyColors.green : FinnyColors.ink2,
                                  backgroundColor: filter == _filter ? FinnyColors.greenSoft : null,
                                ),
                                child: Text(label),
                              ),
                          ]),
                          const SizedBox(height: 8),
                          const Divider(height: 1),
                          if (items.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 54),
                              child: all.isEmpty
                                  ? TextButton.icon(
                                      onPressed: () => page._edit(context, null),
                                      icon: const Icon(Icons.add_circle_outline),
                                      label: const Text('添加第一项订阅'),
                                    )
                                  : const Text('没有符合条件的订阅', style: TextStyle(color: FinnyColors.ink2)),
                            ),
                          for (final s in items) _row(s, today),
                        ]),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      flex: 4,
                      child: _calendar(period, today, paid, charges),
                    ),
                  ]),
                ],
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _metric(String name, String value, String caption, {Color color = FinnyColors.ink}) =>
      Expanded(
        child: Padding(
          padding: const EdgeInsets.only(right: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(color: FinnyColors.ink2, fontSize: 13)),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(value, style: numStyle.copyWith(
                fontSize: 26, fontWeight: FontWeight.w700, color: color,
              )),
            ),
            const SizedBox(height: 4),
            Text(caption, style: const TextStyle(fontSize: 12, color: FinnyColors.ink2)),
          ]),
        ),
      );

  Widget _row(Subscription s, DateTime today) {
    final due = s.isActive && !s.nextDue.isAfter(today);
    final category = s.categoryId == null ? '其他' : state.categoryById(s.categoryId!).name;
    final status = switch (s.status) {
      SubStatus.active => page._dueLabel(s, today),
      SubStatus.paused => '已暂停',
      SubStatus.cancelled => '已取消',
    };
    return InkWell(
      onTap: () => page._edit(context, s),
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
        child: Row(children: [
          SubscriptionIcon(sub: s, size: 38),
          const SizedBox(width: 10),
          Expanded(
            flex: 4,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              Text('$category · ${s.cycleLabel}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: FinnyColors.ink2, fontSize: 12)),
            ]),
          ),
          Expanded(
            flex: 3,
            child: Text(status, style: TextStyle(
              color: due ? FinnyColors.orangeText : FinnyColors.ink2, fontSize: 13,
            )),
          ),
          Expanded(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(page._price(s), style: numStyle.copyWith(fontWeight: FontWeight.w600, fontSize: 15)),
            ),
          ),
          SizedBox(
            width: 124,
            child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              if (due) ...[
                TextButton(onPressed: () => page._settle(context, s), child: const Text('已扣款')),
                IconButton(
                  tooltip: '跳过本期',
                  onPressed: () => page._settle(context, s, skip: true),
                  icon: const Icon(Icons.skip_next_outlined, size: 20),
                ),
              ] else
                IconButton(
                  tooltip: '编辑订阅',
                  onPressed: () => page._edit(context, s),
                  icon: const Icon(Icons.edit_outlined, color: FinnyColors.ink2, size: 18),
                ),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _calendar(Period period, DateTime today, List<Txn> paid,
      List<({Subscription subscription, DateTime due})> charges) {
    final paidDays = {for (final t in paid) dateOnly(t.time)};
    final dueDays = {for (final c in charges) c.due};
    final selected = _selectedDay;
    final day = selected != null && period.contains(selected) ? selected : null;
    final offset = period.start.weekday - 1;
    final events = [
      for (final t in paid)
        (date: dateOnly(t.time), title: t.note, amount: '¥${formatYuan(t.amount)}', sub: null as Subscription?),
      for (final c in charges)
        (date: c.due, title: c.subscription.name, amount: page._price(c.subscription), sub: c.subscription),
    ]..sort((a, b) => a.date.compareTo(b.date));
    final visible = events.where((e) => day == null || e.date == day).toList();
    return FCard(
      padding: const EdgeInsets.all(16),
      child: Column(children: [
        Row(children: [
          const Expanded(child: Text('扣款日历', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          _dot(FinnyColors.green), const Text(' 已付   ', style: TextStyle(fontSize: 12)),
          _dot(FinnyColors.orange), const Text(' 待扣', style: TextStyle(fontSize: 12)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          for (final name in weekdayNames)
            Expanded(child: Center(child: Text(name, style: const TextStyle(color: FinnyColors.ink2, fontSize: 12)))),
        ]),
        const SizedBox(height: 6),
        for (var row = 0; row < offset + period.days; row += 7)
          Row(children: [
            for (var i = row - offset; i < row + 7 - offset; i++)
              Expanded(
                child: i < 0 || i >= period.days
                    ? const SizedBox.shrink()
                    : _day(period.dayAt(i), today, day, paidDays, dueDays),
              ),
          ]),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Row(children: [
          Expanded(child: Text(day == null ? '扣款时间线' : '${day.month}月${day.day}日',
              style: const TextStyle(fontWeight: FontWeight.w600))),
          if (day != null)
            TextButton(onPressed: () => setState(() => _selectedDay = null), child: const Text('查看全部'))
          else
            Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text('${events.length} 笔')),
        ]),
        if (visible.isEmpty)
          const Padding(padding: EdgeInsets.all(12),
              child: Text('暂无扣款', style: TextStyle(color: FinnyColors.ink2))),
        for (final e in visible)
          InkWell(
            onTap: e.sub == null ? null : () => page._edit(context, e.sub),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                _dot(e.sub == null ? FinnyColors.green : FinnyColors.orange),
                const SizedBox(width: 8),
                Text('${e.date.month}/${e.date.day}', style: const TextStyle(fontSize: 12, color: FinnyColors.ink2)),
                const SizedBox(width: 10),
                Expanded(child: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis)),
                Text(e.amount, style: numStyle.copyWith(fontWeight: FontWeight.w600, fontSize: 13)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _day(DateTime d, DateTime today, DateTime? selected,
      Set<DateTime> paid, Set<DateTime> due) {
    final chosen = d == selected;
    return Material(
      borderRadius: BorderRadius.circular(9),
      color: chosen ? FinnyColors.green : d == today ? FinnyColors.greenSoft : FinnyColors.card,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () => setState(() => _selectedDay = chosen ? null : d),
        child: SizedBox(
          height: 38,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('${d.day}', style: numStyle.copyWith(
              color: chosen ? Colors.white : FinnyColors.ink, fontSize: 13,
              fontWeight: d == today || chosen ? FontWeight.w700 : FontWeight.w400,
            )),
            SizedBox(height: 9, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (paid.contains(d)) _dot(chosen ? Colors.white : FinnyColors.green),
              if (due.contains(d)) _dot(FinnyColors.orange),
            ])),
          ]),
        ),
      ),
    );
  }

  Widget _dot(Color color) => Container(
    width: 6, height: 6,
    margin: const EdgeInsets.symmetric(horizontal: 1),
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}
