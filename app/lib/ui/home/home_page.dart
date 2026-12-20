import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/entry_parser.dart';
import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/budget/budget_page.dart';
import 'package:finny/ui/entry/entry_sheet.dart';
import 'package:finny/ui/home/budget_card.dart';
import 'package:finny/ui/home/ledger_composer.dart';
import 'package:finny/ui/search/search_page.dart';
import 'package:finny/ui/settings/settings_page.dart';
import 'package:finny/ui/subscriptions/subscription_deck.dart';
import 'package:finny/ui/subscriptions/subscription_page.dart';
import 'package:finny/ui/subscriptions/subscription_sheet.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:finny/ui/trends/trends_page.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});
  final AppState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final _input = TextEditingController();
  final _inputFocus = FocusNode();
  final _composerKey = GlobalKey();
  bool _busy = false;

  AppState get state => widget.state;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh, onPause: state.sync.pause);
    state.sync.start();
  }

  Future<void> _refresh() async {
    try {
      await state.refreshSubscriptions();
      state.sync.resume();
    } catch (_) {
      if (mounted) showSnack(context, '订阅刷新失败，请重新打开应用核对');
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    state.sync.pause();
    _input.dispose();
    _inputFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    final parsed = EntryParser.parse(text, state.clock());
    if (parsed.amountCents == null) {
      showSnack(context, '没识别到金额，试试这样写：午饭 35');
      return;
    }
    setState(() => _busy = true);
    final alerts = await showEntrySheet(context, state, parsed: parsed, input: text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (alerts != null) {
      _input.clear();
      if (alerts.isNotEmpty) showSnack(context, alerts.join('；'));
    }
    _inputFocus.requestFocus();
  }

  Future<void> _edit(Txn txn) async {
    final alerts = await showEntrySheet(context, state, existing: txn);
    if (!mounted || alerts == null) return;
    if (alerts.isNotEmpty) showSnack(context, alerts.join('；'));
  }

  Future<void> _pickPeriod() async {
    final options = await state.periodOptions();
    if (!mounted) return;
    final picked = await showDialog<Period>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('选择月份'),
        children: [
          for (final p in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, p),
              child: Text(
                p.historyLabel,
                style: TextStyle(
                  fontWeight: p == state.selectedPeriod ? FontWeight.w700 : FontWeight.w400,
                  color: p == state.selectedPeriod ? FinnyColors.green : FinnyColors.ink,
                ),
              ),
            ),
        ],
      ),
    );
    if (picked != null) await state.selectPeriod(picked);
  }

  void _open(Widget page) {
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void _openBudget(BudgetStatus status) {
    if (status.isCurrent) {
      _open(BudgetPage(state: state));
    } else {
      showPastBudgetDialog(context, state, month: (
        period: status.period, spent: status.spent, base: state.baseBudget, budget: status.budget,
      ));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final status = state.status;
        if (isWideWindows(context)) return _desktop(status);
        return Scaffold(
          body: SafeArea(
            child: Narrow(
              child: Stack(
                children: [
                  ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 110),
                    children: [
                      _actionRow(),
                      if (status != null)
                        BudgetCard(
                          status: status,
                          onTap: () => _openBudget(status),
                        ),
                      if (state.viewingCurrent) _subscriptionSummary(),
                      _recordsHeader(),
                      ..._dayGroups(),
                    ],
                  ),
                  const Positioned(
                    left: 0, right: 0, bottom: 0, height: 110,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x00F3F4F1), FinnyColors.bg],
                            stops: [0, 0.55],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(left: 12, right: 12, bottom: 16, child: _composer()),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _desktop(BudgetStatus? status) {
    return Scaffold(
      body: Narrow(
        maxWidth: 1280,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 16, 28, 16),
          child: Column(children: [
            Row(children: [
              SvgPicture.asset('assets/finny.svg', width: 34, height: 34),
              const SizedBox(width: 10),
              const Text(kReleaseMode ? 'Finny' : 'Finny Dev',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700,
                      color: kReleaseMode ? FinnyColors.ink : FinnyColors.orangeText)),
              const SizedBox(width: 18),
              TextButton.icon(
                onPressed: _pickPeriod,
                icon: const Icon(Icons.calendar_today_outlined, size: 16),
                label: Text(state.selectedPeriod.label),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: () => _open(SubscriptionListPage(state: state)),
                icon: const Icon(Icons.event_repeat_outlined, size: 18),
                label: const Text('订阅管理'),
              ),
              TextButton.icon(
                onPressed: () => _open(TrendsPage(state: state)),
                icon: const Icon(Icons.show_chart, size: 18),
                label: const Text('趋势'),
              ),
              IconButton(
                tooltip: '设置',
                onPressed: () => _open(SettingsPage(state: state)),
                icon: const Icon(Icons.settings_outlined),
              ),
            ]),
            const SizedBox(height: 18),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 4,
                  child: ListView(primary: false, children: [
                    if (status != null)
                      BudgetCard(status: status, onTap: () => _openBudget(status)),
                    if (state.viewingCurrent) _subscriptionSummary(),
                    const SizedBox(height: 4),
                    _composer(),
                    if (state.viewingCurrent)
                      SubscriptionDeck.home(
                        state: state,
                        onOpen: (sub) => SubscriptionSheet.showDesktop(context, state, sub),
                      ),
                  ]),
                ),
                const SizedBox(width: 24),
                Expanded(
                  flex: 5,
                  child: ListView(children: [_recordsHeader(), ..._dayGroups()]),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _actionRow() => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          SvgPicture.asset('assets/finny.svg', width: 30, height: 30),
          if (!kReleaseMode)
            const Text(' DEV', style: TextStyle(color: FinnyColors.orangeText, fontWeight: FontWeight.w700)),
          const SizedBox(width: 6),
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: _pickPeriod,
                child: Text('${state.selectedPeriod.label} ▾',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 15, color: FinnyColors.ink)),
              ),
            ),
          ),
          IconButton(
            tooltip: '趋势',
            onPressed: () => _open(TrendsPage(state: state)),
            icon: const Icon(Icons.show_chart),
          ),
          IconButton(
            tooltip: '设置',
            onPressed: () => _open(SettingsPage(state: state)),
            icon: const Icon(Icons.settings_outlined),
          ),
        ]),
      );

  Widget _subscriptionSummary() {
    final summary = state.subscriptionSummary;
    final overdue = state.subscriptions.any(
        (s) => s.isActive && s.nextDue.isBefore(state.selectedPeriod.start));
    final now = state.clock();
    final soon = state.subscriptions.where((s) =>
        s.isActive && s.daysUntilDue(now) >= 0 && s.daysUntilDue(now) <= 3).firstOrNull;
    final remaining = state.status?.remaining;
    final labels = [
      if (summary.count > 0) '待扣 ${summary.count} 笔 ¥${formatYuan(summary.cents)}',
      if (summary.foreignCount > 0) '外币 ${summary.foreignCount} 笔待确认',
      if (overdue) '往期待处理',
    ];
    if (labels.isEmpty && soon == null) return const SizedBox.shrink();
    final days = soon?.daysUntilDue(now);
    final reminder = soon == null ? null : '${soon.name} · ${days == 0 ? '今天' : '$days 天后'}到期';
    final details = [
      if (remaining != null && summary.count > 0)
        '预留后可用 ¥${formatYuan(remaining - summary.cents)}',
      if (reminder != null && labels.isNotEmpty) reminder,
    ];
    return FCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        onTap: () => _open(SubscriptionListPage(state: state)),
        leading: const Icon(Icons.event_repeat_outlined, color: FinnyColors.green),
        title: Text(labels.isEmpty ? reminder! : labels.join(' · '),
            style: const TextStyle(fontSize: 14)),
        subtitle: details.isEmpty
            ? null
            : Text(details.join(' · '),
                style: TextStyle(color: remaining != null && remaining < summary.cents
                    ? FinnyColors.red : FinnyColors.green)),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  Widget _recordsHeader() => Row(children: [
        const Expanded(
          child: Text('记录明细', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
        ),
        TextButton.icon(
          onPressed: () => _open(SearchPage(state: state)),
          icon: const Icon(Icons.search, size: 18),
          label: const Text('搜索'),
        ),
      ]);

  List<Widget> _dayGroups() {
    if (state.txns.isEmpty) {
      return [
        const FCard(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: Text(
                '这个月还没有记录\n在下面输入一句话试试，例如「午饭 35」',
                textAlign: TextAlign.center,
                style: TextStyle(color: FinnyColors.ink3, height: 1.7),
              ),
            ),
          ),
        ),
      ];
    }
    final groups = <DateTime, List<Txn>>{};
    for (final t in state.txns) {
      groups.putIfAbsent(dateOnly(t.time), () => []).add(t);
    }
    final today = dateOnly(state.clock());
    return [
      for (final entry in groups.entries)
        FCard(
          padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Text(_dayLabel(entry.key, today),
                        style: const TextStyle(fontSize: 13, color: FinnyColors.ink2)),
                    const Spacer(),
                    Text(
                      '支 ¥${formatYuan(entry.value.fold(0, (s, t) => s + t.amount))}',
                      style: const TextStyle(fontSize: 13, color: FinnyColors.ink2).merge(numStyle),
                    ),
                  ],
                ),
              ),
              const Divider(),
              for (final t in entry.value) _txnRow(t),
            ],
          ),
        ),
    ];
  }

  String _dayLabel(DateTime day, DateTime today) {
    final diff = daysBetween(day, today);
    final prefix = switch (diff) { 0 => '今天 ', 1 => '昨天 ', 2 => '前天 ', _ => '' };
    return '$prefix${day.month}月${day.day}日 周${weekdayNames[day.weekday - 1]}';
  }

  Widget _txnRow(Txn t) {
    final c = state.categoryById(t.categoryId);
    final title = t.note.isEmpty ? c.name : t.note;
    final showTag = {ClassSource.history, ClassSource.keyword, ClassSource.rule}
        .contains(t.classSource);
    final time = '${t.time.hour.toString().padLeft(2, '0')}:${t.time.minute.toString().padLeft(2, '0')}';
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: () => _edit(t),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 9),
        child: Row(
          children: [
            CategoryBadge(name: c.name, icon: c.icon, color: c.color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 15)),
                      ),
                      if (t.classSource.aiChecked) SourceTag(t.classSource.label),
                      if (t.origin == EntryOrigin.subscription)
                        const SourceTag('订阅')
                      else if (t.origin == EntryOrigin.imported)
                        const SourceTag('导入')
                      else if (showTag)
                        SourceTag(t.classSource.label),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text('$time · ${c.name}',
                      style: const TextStyle(fontSize: 12, color: FinnyColors.ink3)),
                ],
              ),
            ),
            Text(
              '-${formatYuan(t.amount)}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600).merge(numStyle),
            ),
          ],
        ),
      ),
    );
  }

  Widget _composer() => LedgerComposer(
    key: _composerKey,
    state: state,
    entry: _input,
    focus: _inputFocus,
    recording: _busy,
    onRecord: _submit,
    onMonth: _pickPeriod,
    onSettings: () => _open(SettingsPage(state: state)),
  );
}
