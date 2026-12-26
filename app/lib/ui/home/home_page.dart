import 'dart:math' as math;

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
import 'package:finny/ui/subscriptions/subscription_page.dart';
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
    if (_busy) return;
    final text = _input.text.trim();
    // 没写内容时打开空白面板，直接填金额。
    final parsed = text.isEmpty ? null : EntryParser.parse(text, state.clock());
    if (parsed != null && parsed.amountCents == null) {
      showSnack(context, '没识别到金额，试试这样写：午饭 35');
      return;
    }
    setState(() => _busy = true);
    // 触屏上关闭面板后不恢复焦点，避免键盘又弹出来挡住记录。
    if (!isDesktop) _inputFocus.unfocus();
    final saved = await openEntry(context, state, parsed: parsed, inPeriod: true);
    if (!mounted) return;
    setState(() => _busy = false);
    if (saved) _input.clear();
    if (isDesktop) _inputFocus.requestFocus();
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
              child: Row(children: [
                Expanded(child: Text(p.historyLabel, style: const TextStyle(fontSize: 14))),
                if (p == state.selectedPeriod) Icon(Icons.check, size: 18, color: context.colors.accent),
              ]),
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
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) {
          final status = state.status;
          final budget = status == null
              ? const SizedBox.shrink()
              : BudgetCard(status: status, onTap: () => _openBudget(status));
          final scaffold = Scaffold(
            body: SafeArea(child: isWide(context) ? _wide(budget) : _narrow(budget)),
          );
          return isWide(context) ? scaffold : _liftSnackBar(scaffold);
        },
      );

  /// 键盘和系统栏以外的可用高度。要在 Scaffold 外面取，它会把里面的键盘高度清零。
  double get _available {
    final padding = MediaQuery.paddingOf(context);
    return MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom - padding.top - padding.bottom;
  }

  /// 输入栏浮在页面底部，Scaffold 不会为它避让，把提示条抬到它上方。
  Widget _liftSnackBar(Widget child) {
    final theme = Theme.of(context);
    final field = math.max(48.0, MediaQuery.textScalerOf(context).scale(15) * 1.5 + 16);
    return Theme(
      data: theme.copyWith(
        snackBarTheme: theme.snackBarTheme.copyWith(
          insetPadding: EdgeInsets.fromLTRB(12, 5, 12, math.min(field + 48, math.max(10, _available / 2))),
        ),
      ),
      child: child,
    );
  }

  Widget _wide(Widget budget) {
    final items = _recordItems();
    final header = <Widget>[_recordsHeader(), if (state.txns.isEmpty) _emptyRecords(wide: true)];
    return Narrow(
        maxWidth: 1200,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 14, 28, 0),
          child: Column(children: [
            _header(wide: true),
            const SizedBox(height: 14),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  flex: 4,
                  child: ListView(
                    primary: false,
                    padding: const EdgeInsets.only(bottom: 24),
                    children: [
                      budget,
                      _composer(),
                      const SizedBox(height: 12),
                      if (state.viewingCurrent) _subscriptions(),
                    ],
                  ),
                ),
                const SizedBox(width: 32),
                Expanded(
                  flex: 5,
                  child: ListView.custom(
                    padding: const EdgeInsets.only(bottom: 24),
                    childrenDelegate: SliverChildBuilderDelegate(
                      (context, i) =>
                          i < header.length ? header[i] : _recordItem(items[i - header.length]),
                      childCount: header.length + items.length,
                    ),
                  ),
                ),
              ]),
            ),
          ]),
        ));
  }

  Widget _narrow(Widget budget) {
    final bg = context.colors.bg;
    final items = _recordItems();
    final header = <Widget>[
      _header(wide: false),
      const SizedBox(height: 8),
      budget,
      if (state.viewingCurrent) _subscriptions(),
      _recordsHeader(),
      if (state.txns.isEmpty) _emptyRecords(wide: false),
    ];
    return Narrow(
      child: Stack(children: [
        ListView.custom(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 116),
          childrenDelegate: SliverChildBuilderDelegate(
            (context, i) =>
                i < header.length ? header[i] : _recordItem(items[i - header.length]),
            childCount: header.length + items.length,
          ),
        ),
        Positioned(
          left: 0, right: 0, bottom: 0, height: 100,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [bg.withValues(alpha: 0), bg],
                  stops: const [0, 0.6],
                ),
              ),
            ),
          ),
        ),
        Positioned(left: 12, right: 12, bottom: 12, child: _composer(available: _available - 12)),
      ]),
    );
  }

  Widget _header({required bool wide}) {
    final c = context.colors;
    return Row(children: [
      SvgPicture.asset('assets/finny.svg', width: 26, height: 26),
      if (wide || !kReleaseMode)
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Text(wide ? (kReleaseMode ? 'Finny' : 'Finny Dev') : 'DEV',
              style: TextStyle(
                fontSize: wide ? 16 : 12,
                fontWeight: FontWeight.w600,
                color: kReleaseMode ? c.ink : c.orangeText,
              )),
        ),
      const SizedBox(width: 4),
      Expanded(
        child: Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            onPressed: _pickPeriod,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(child: Text(state.selectedPeriod.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
              const SizedBox(width: 2),
              const Icon(Icons.expand_more, size: 18),
            ]),
          ),
        ),
      ),
      _nav('订阅', Icons.event_repeat_outlined, SubscriptionListPage(state: state), wide),
      _nav('趋势', Icons.show_chart, TrendsPage(state: state), wide),
      ListenableBuilder(
        listenable: state.sync,
        builder: (context, _) => IconButton(
          tooltip: state.sync.needsAttention ? '设置 · 同步需要处理' : '设置',
          onPressed: () => _open(SettingsPage(state: state)),
          icon: Badge(
            isLabelVisible: state.sync.needsAttention,
            backgroundColor: c.orange,
            smallSize: 7,
            child: const Icon(Icons.settings_outlined),
          ),
        ),
      ),
    ]);
  }

  Widget _nav(String label, IconData icon, Widget page, bool wide) => wide
      ? TextButton.icon(onPressed: () => _open(page), icon: Icon(icon, size: 18), label: Text(label))
      : IconButton(tooltip: label, onPressed: () => _open(page), icon: Icon(icon));

  /// 有待扣、逾期或临近的扣款时才出现。
  Widget _subscriptions() {
    final c = context.colors;
    final now = state.clock();
    final summary = state.subscriptionSummary;
    final overdue = state.subscriptions
        .any((s) => s.isActive && s.nextDue.isBefore(state.selectedPeriod.start));
    final soon = state.subscriptions.where((s) => s.isSoon(now)).firstOrNull;
    final remaining = state.status?.remaining;
    final labels = [
      if (summary.count > 0) '待扣 ${summary.count} 笔 ${formatMoney(summary.cents)}',
      if (summary.foreignCount > 0) '外币 ${summary.foreignCount} 笔待确认',
      if (overdue) '往期待处理',
    ];
    if (labels.isEmpty && soon == null) return const SizedBox.shrink();
    final days = soon?.daysUntilDue(now);
    final reminder = soon == null
        ? null
        : '${soon.name} ${switch (days!) { 0 => '今天', 1 => '明天', _ => '$days 天后' }}扣款';
    final left = remaining == null || summary.count == 0 ? null : remaining - summary.cents;
    return FCard(
      onTap: () => _open(SubscriptionListPage(state: state)),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(labels.isEmpty ? reminder! : labels.join(' · '), style: const TextStyle(fontSize: 14).merge(numStyle)),
            if (left != null)
              Text('预留后可用 ${formatMoney(left)}',
                  style: context.caption.merge(numStyle).copyWith(color: left < 0 ? c.red : null)),
            if (reminder != null && labels.isNotEmpty) Text(reminder, style: context.caption),
          ]),
        ),
        Icon(Icons.chevron_right, size: 18, color: c.ink3),
      ]),
    );
  }

  Widget _recordsHeader() => Padding(
        padding: const EdgeInsets.only(left: 8),
        child: Row(children: [
          const Text('记录', style: titleStyle),
          const SizedBox(width: 8),
          if (state.txns.isNotEmpty) Text('${state.txns.length} 笔', style: context.caption),
          const Spacer(),
          IconButton(
            tooltip: '搜索',
            onPressed: () => _open(SearchPage(state: state)),
            icon: const Icon(Icons.search),
          ),
        ]),
      );

  /// 按天分组后的记录条目：日期小计在前，接着是当天各笔账单。
  List<_RecordEntry> _recordItems() {
    if (state.txns.isEmpty) return const [];
    final groups = <DateTime, List<Txn>>{};
    for (final t in state.txns) {
      groups.putIfAbsent(dateOnly(t.time), () => []).add(t);
    }
    return [
      for (final MapEntry(key: day, value: txns) in groups.entries) ...[
        _DayEntry(day, txns.fold<int>(0, (sum, t) => sum + t.amount)),
        for (final (i, t) in txns.indexed) _TxnEntry(t, last: i == txns.length - 1),
      ],
    ];
  }

  /// 列表只按需构建可见的行，月份里笔数多时不用一次建完所有记录。
  Widget _recordItem(_RecordEntry item) => switch (item) {
        _DayEntry(:final day, :final total) => Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
              child: Row(children: [
                Expanded(child: Text(_dayLabel(day, dateOnly(state.clock())), style: context.caption)),
                Text(formatMoney(total), style: context.caption.merge(numStyle)),
              ]),
            ),
            const Divider(),
            const SizedBox(height: 4),
          ]),
        _TxnEntry(:final txn, :final last) => Padding(
            padding: EdgeInsets.only(bottom: last ? 6 : 0),
            child: TxnRow(
              txn: txn,
              category: state.categoryById(txn.categoryId),
              onTap: () => openEntry(context, state, existing: txn, inPeriod: true),
            ),
          ),
      };

  Widget _emptyRecords({required bool wide}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48),
        child: Column(children: [
          Text(state.viewingCurrent ? '本月还没有记录' : '这个月没有记录',
              style: TextStyle(fontSize: 14, color: context.colors.ink2)),
          const SizedBox(height: 4),
          if (state.viewingCurrent)
            Text(wide ? '在左侧输入「午饭 35」试试' : '在下面输入「午饭 35」试试', style: context.caption),
        ]),
      );

  String _dayLabel(DateTime day, DateTime today) {
    final prefix = switch (daysBetween(day, today)) { 0 => '今天 · ', 1 => '昨天 · ', 2 => '前天 · ', _ => '' };
    return '$prefix${day.month}月${day.day}日 周${weekdayNames[day.weekday - 1]}';
  }

  Widget _composer({double? available}) => LedgerComposer(
        key: _composerKey,
        available: available,
        state: state,
        entry: _input,
        focus: _inputFocus,
        recording: _busy,
        onRecord: _submit,
        onMonth: _pickPeriod,
        onSettings: () => _open(SettingsPage(state: state)),
      );
}

/// 首页记录列表的一项：某天的小计，或者当天的某一笔。
sealed class _RecordEntry {
  const _RecordEntry();
}

class _DayEntry extends _RecordEntry {
  const _DayEntry(this.day, this.total);
  final DateTime day;
  final int total;
}

class _TxnEntry extends _RecordEntry {
  const _TxnEntry(this.txn, {required this.last});
  final Txn txn;
  final bool last;
}
