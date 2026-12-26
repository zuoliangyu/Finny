import 'package:flutter/foundation.dart' show ChangeNotifier;

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/core/trend_data.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/ai/ai_scan.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/services/sync/sync_controller.dart';
import 'package:finny/services/vault.dart';

/// 全局状态：持有数据库、设置和首页数据，变化时通知界面刷新。
class AppState extends ChangeNotifier {
  AppState({
    required this.repo,
    required this.settingsStore,
    SubscriptionRepository? subscriptionRepo,
    DateTime Function()? clock,
    Future<AiChoice?> Function(AiConfig config, String note, List<String> names)? aiCall,
  })  : clock = clock ?? DateTime.now,
        _overrideAiCall = aiCall,
        _subRepo = subscriptionRepo ?? SubscriptionRepository(repo.db);

  final Repository repo;
  final SubscriptionRepository _subRepo;
  final SettingsStore settingsStore;
  late final sync = SyncController(this);

  @override
  void dispose() {
    sync.dispose();
    super.dispose();
  }
  final DateTime Function() clock;
  final Future<AiChoice?> Function(AiConfig config, String note, List<String> names)? _overrideAiCall;

  AppSettings settings = const AppSettings();
  List<Category> categories = const [];
  List<LearnedMapping> learned = const [];
  List<Subscription> subscriptions = const [];

  late Period selectedPeriod;
  List<Txn> txns = const [];
  BudgetStatus? status;

  /// 首页当前周期的基础预算（不含顺延），用于预算页回显。
  int? baseBudget;
  int carry = 0;

  Map<int, Category>? _categoryIndex;

  /// 最近 90 天的常用分类。账本变化（重新加载）后失效，下次分类时再查。
  List<int>? _frequentIds;

  /// [status] 的计算时刻，用来判断今天能否直接复用。
  DateTime? _statusAt;

  Period get currentPeriod => Period.containing(clock(), settings.startDay);
  bool get viewingCurrent => selectedPeriod == currentPeriod;

  Category categoryById(int id) {
    final index = _categoryIndex ??= {for (final c in categories) c.id: c};
    return index[id] ?? categories.firstWhere((c) => c.isFallback);
  }

  Future<void> init() async {
    settings = await settingsStore.load();
    selectedPeriod = currentPeriod;
    await _reloadMeta();
    await refreshSubscriptions();
    notifyListeners();
  }

  Future<void> _reloadMeta() async {
    categories = await repo.categories();
    _categoryIndex = null;
    learned = await repo.learnedMappings();
  }

  Future<void> refreshAfterSync() async {
    final oldStart = settings.startDay;
    settings = await settingsStore.load();
    if (settings.startDay != oldStart) selectedPeriod = currentPeriod;
    await _reloadMeta();
    await _reloadSubscriptions();
    await reload();
  }

  Future<void> _reloadSubscriptions() async {
    subscriptions = await _subRepo.all();
  }

  /// 重新读取首页周期的账单和预算状态。
  Future<void> reload() async {
    final period = selectedPeriod;
    txns = await repo.txnsBetween(period.start, period.end);
    status = await statusFor(period);
    _statusAt = clock();
    _frequentIds = null;
    notifyListeners();
  }

  /// 今天算好的当前周期状态。查看往期或跨天后为 null，需要重新查询。
  BudgetStatus? get freshStatus {
    final s = status;
    final at = _statusAt;
    if (s == null || at == null) return null;
    return viewingCurrent && dateOnly(at) == dateOnly(clock()) ? s : null;
  }

  /// 本周期和今日的支出，一次查询取回。
  Future<BudgetStatus> statusFor(Period period) async {
    final now = clock();
    final today = dateOnly(now);
    final sums = await repo.totalsBetween(
      period.start,
      period.end,
      todayStart: today,
      todayEnd: today.add(const Duration(days: 1)),
    );
    final budget = await effectiveBudget(period);
    return BudgetCalculator.compute(
      period: period,
      budget: budget,
      spent: sums.spent,
      spentToday: period.contains(now) ? sums.today : 0,
      now: now,
    );
  }

  /// 连续有预算的往期按基础预算之和减去总支出，只需一次区间查询。
  Future<int> _carryInto(Period period, BudgetSchedule budgets) async {
    final earliest = budgets.earliest;
    if (!settings.rollover || earliest == null || budgets.baseFor(period.key) == null) return 0;
    var first = period;
    var total = 0;
    while (first.key.compareTo(earliest) > 0) {
      final previous = first.previous;
      final base = budgets.baseFor(previous.key);
      if (base == null) break;
      total += base;
      first = previous;
    }
    if (first == period) return 0;
    return BudgetCalculator.carryOver(
      previousBudget: total,
      previousSpent: await repo.totalBetween(first.start, period.start),
    );
  }

  Future<int?> effectiveBudget(Period period, {BudgetSchedule? schedule}) async {
    final budgets = schedule ?? await repo.budgetSchedule();
    final base = budgets.baseFor(period.key);
    final extra = await _carryInto(period, budgets);
    if (period == selectedPeriod) {
      baseBudget = base;
      carry = extra;
    }
    return base == null ? null : base + extra;
  }

  Future<void> selectPeriod(Period period) async {
    selectedPeriod = period;
    await reload();
  }

  /// 从最早的账单或预算开始，包含中间没有消费的月份。
  Future<List<Period>> periodOptions({BudgetSchedule? schedule}) async {
    final current = currentPeriod;
    final earliest = await repo.earliestTxnTime();
    final firstBudget = (schedule ?? await repo.budgetSchedule()).earliest;
    var first = earliest == null ? current : Period.containing(earliest, current.startDay);
    if (firstBudget != null && firstBudget.compareTo(first.key) < 0) {
      first = Period.fromKey(firstBudget, current.startDay);
    }
    return [
      current,
      for (var p = current.previous; !p.start.isBefore(first.start); p = p.previous) p,
    ];
  }

  // ---------- 订阅 ----------

  /// 预计支出只供预留参考，实际入账后移出列表。
  List<({Subscription subscription, DateTime due})> get pendingCharges {
    final charges = [
      for (final s in subscriptions)
        for (final due in s.pendingIn(selectedPeriod))
          (subscription: s, due: due),
    ];
    charges.sort((a, b) => a.due.compareTo(b.due));
    return charges;
  }

  ({int cents, int count, int foreignCount}) get subscriptionSummary {
    var cents = 0, count = 0, foreignCount = 0;
    for (final charge in pendingCharges) {
      if (charge.subscription.currency == 'CNY') {
        cents += charge.subscription.amountCents;
        count++;
      } else {
        foreignCount++;
      }
    }
    return (cents: cents, count: count, foreignCount: foreignCount);
  }

  /// 启用中的人民币订阅折算到每月和每年，外币只计项数。
  ({int monthly, int yearly, int foreignCount}) get recurringCost {
    final active = subscriptions.where((s) => s.isActive);
    final cny = active.where((s) => s.currency == 'CNY');
    final monthly = cny.fold<double>(0, (sum, s) => sum + s.monthlyCents);
    return (monthly: monthly.round(), yearly: (monthly * 12).round(), foreignCount: active.length - cny.length);
  }

  Future<List<Txn>> subscriptionCharges(int id) => _subRepo.charges(id);

  Future<void> saveSubscription(SubscriptionDraft draft) async {
    if (draft.id == null) {
      await _subRepo.add(draft, now: clock());
    } else {
      await _subRepo.update(draft.id!, draft, now: clock());
    }
    await refreshSubscriptions();
  }

  Future<void> deleteSubscription(int id) async {
    await _subRepo.delete(id);
    await _reloadSubscriptions();
    notifyListeners();
  }

  int get _fallbackId => categories.firstWhere((c) => c.isFallback).id;

  /// 启动及恢复前台时只自动处理单期人民币扣款，多期积压留给用户逐笔操作。
  Future<void> refreshSubscriptions() async {
    final now = clock();
    if (status?.isCurrent == true && !viewingCurrent) selectedPeriod = currentPeriod;
    final items = await _subRepo.all();
    var changed = false;
    for (final s in items) {
      if (!s.isActive || !s.autoRecord || s.daysUntilDue(now) > 0 || s.hasBacklog(now)) continue;
      await _subRepo.settle(s, now: now, fallbackId: _fallbackId, automatic: true);
      changed = true;
    }
    subscriptions = changed ? await _subRepo.all() : items;
    await reload();
  }

  Future<void> settleSubscription(Subscription s, {bool skip = false, int? paidCents}) async {
    await _subRepo.settle(s, now: clock(), fallbackId: _fallbackId, skip: skip, paidCents: paidCents);
    await _reloadSubscriptions();
    await reload();
  }

  // ---------- 记账 ----------

  Future<AiScan> prepareAiScan() async {
    final config = settings.activeAi;
    if (config == null) throw StateError('请先选用 AI 配置');
    final override = _overrideAiCall;
    return AiScan.prepare(repo, config, override == null ? null : (notes, names) async => [
      for (final note in notes) (await override(config, note, names))?.category,
    ]);
  }

  Future<CategorySuggestion> suggest(String note, {bool allowAi = true}) async {
    final frequent = _frequentIds ??= await repo.frequentCategoryIds(now: clock());
    final local = LocalClassifier(
      categories: categories,
      learned: {for (final m in learned) m.key: m.categoryId},
    );
    final config = settings.activeAi;
    final names = categories.map((c) => c.name).toList();
    final pipeline = SuggestionPipeline(
      local: local,
      frequentCategoryIds: frequent,
      aiOnlyWhenLocalMisses: settings.aiOnlyWhenLocalMisses,
      ai: allowAi && config != null && config.isComplete
          ? (n) => (_overrideAiCall ?? _defaultAiCall)(config, n, names) : null,
    );
    return pipeline.suggest(note);
  }

  /// 保存一笔账，返回需要提示的预算提醒。
  Future<List<String>> save(TxnDraft draft) async {
    final now = clock();
    final current = currentPeriod;
    // 正看着本期且首页状态是今天算的直接复用，省一次查询。
    final before = freshStatus ?? await statusFor(current);
    final old = draft.id == null ? null : await repo.txnById(draft.id!);
    await repo.saveTxn(draft, now: now);
    // 只改旧账单的金额或时间时，不能把后来学到的分类改回去。
    final relearn = old == null || old.categoryId != draft.categoryId || old.note != draft.note.trim();
    if (relearn && draft.note.trim().isNotEmpty && draft.classSource != ClassSource.fallback) {
      await repo.learn(draft.note, draft.categoryId, now: now);
      learned = await repo.learnedMappings();
    }
    await reload();
    // reload 已重新算过首页状态；正在看本期时它就是要用的保存后状态。
    final after = viewingCurrent ? status! : await statusFor(current);
    if (!current.contains(draft.time)) return const [];
    return budgetAlerts(before, after, isToday: dateOnly(draft.time) == dateOnly(now));
  }

  List<String> budgetAlerts(BudgetStatus before, BudgetStatus after, {required bool isToday}) {
    final alerts = <String>[];
    final b = before.usedRatio;
    final a = after.usedRatio;
    if (a != null && b != null) {
      if (b < 1 && a >= 1) {
        alerts.add('本月预算已超支 ¥${formatYuan(-(after.remaining ?? 0))}');
      } else if (settings.alertAt80 && b < 0.8 && a >= 0.8) {
        alerts.add('本月预算已用 ${(a * 100).floor()}%，剩余 ¥${formatYuan(after.remaining ?? 0)}');
      }
    }
    if (settings.alertDailyOver && isToday && !before.overToday && after.overToday) {
      alerts.add('今日超支 ¥${formatYuan(-(after.todayAllowance ?? 0))}');
    }
    return alerts;
  }

  Future<Map<String, Object?>?> deleteTxn(int id) async {
    final row = await repo.deleteTxn(id);
    await reload();
    return row;
  }

  Future<void> restoreTxn(Map<String, Object?> row) async {
    await repo.restoreTxn(row);
    await reload();
  }

  // ---------- 预算与设置 ----------

  Future<void> setBudget(int amount) async {
    await repo.setBudget(currentPeriod.key, amount);
    await reload();
  }

  Future<void> updateSettings(AppSettings next) async {
    final startDayChanged = next.startDay != settings.startDay;
    final base = startDayChanged ? (await repo.budgetSchedule()).baseFor(currentPeriod.key) : null;
    if (identical(settings.aiProfiles, next.aiProfiles) &&
        settings.activeAiId == next.activeAiId &&
        settings.aiOnlyWhenLocalMisses == next.aiOnlyWhenLocalMisses) {
      await settingsStore.saveBudget(next);
    } else {
      await settingsStore.save(next);
    }
    settings = next;
    if (startDayChanged) {
      selectedPeriod = currentPeriod;
      // 改起始日可能让本期换成更早的月份，沿用原来的预算，不让它凭空消失。
      if (base != null) await repo.inheritBudget(currentPeriod.key, base);
    }
    await reload();
  }

  /// 清除无法读取的密钥库，之后可以重新配置 AI 和同步。账本不受影响。
  Future<void> clearVault() async {
    if (sync.busy) throw StateError('同步进行中');
    await resetVault();
    await sync.disconnect();
    settings = await settingsStore.load();
    notifyListeners();
  }

  Future<int> setPastBudgets(Period first, Period last, int amount, {required bool onlyMissing}) async {
    final current = currentPeriod;
    if (first.startDay != current.startDay || !last.start.isBefore(current.start)) {
      throw ArgumentError('只能设置已经结束的预算周期');
    }
    final count = await repo.setPastBudgets(first, last, amount, onlyMissing: onlyMissing);
    await reload();
    return count;
  }

  Future<List<BudgetMonth>> pastPeriods({BudgetSchedule? schedule}) async {
    final budgets = schedule ?? await repo.budgetSchedule();
    final periods = await periodOptions(schedule: budgets);
    if (periods.length == 1) return [];
    final months = await _budgetMonths(periods.last, periods.first, budgets);
    return months.reversed.toList();
  }

  /// 从最早显示的月份向后累计，趋势图也要带入图表范围以前的余额。
  Future<List<BudgetMonth>> _budgetMonths(Period first, Period end, BudgetSchedule budgets) async {
    var extra = await _carryInto(first, budgets);
    final daily = await repo.dailyTotals(first.start, end.start);
    final totals = <Period, int>{};
    for (final entry in daily.entries) {
      final period = Period.containing(entry.key, first.startDay);
      totals[period] = (totals[period] ?? 0) + entry.value;
    }
    final months = <BudgetMonth>[];
    for (var period = first; period.start.isBefore(end.start); period = period.next) {
      final base = budgets.baseFor(period.key);
      final spent = totals[period] ?? 0;
      final budget = base == null ? null : base + extra;
      months.add((period: period, spent: spent, base: base, budget: budget));
      extra = settings.rollover ? BudgetCalculator.carryOver(previousBudget: budget, previousSpent: spent) : 0;
    }
    return months;
  }

  // ---------- 分类 ----------

  Future<void> saveCategory({
    int? id,
    required String name,
    required String icon,
    required int color,
    required List<String> keywords,
  }) async {
    if (id == null) {
      await repo.addCategory(name: name, icon: icon, color: color, keywords: keywords);
    } else {
      await repo.updateCategory(id, name: name, icon: icon, color: color, keywords: keywords);
    }
    await _reloadMeta();
    await reload();
  }

  Future<void> deleteCategory(int id) async {
    await repo.deleteCategory(id);
    await _reloadMeta();
    await _reloadSubscriptions();
    await reload();
  }

  Future<void> forget(String key) async {
    await repo.forget(key);
    learned = await repo.learnedMappings();
    notifyListeners();
  }

  Future<void> restoreLearned(LearnedMapping mapping) async {
    await repo.restoreLearned(mapping);
    learned = await repo.learnedMappings();
    notifyListeners();
  }

  /// 「测试连接」：用固定的一句话跑一次分类，返回结果和耗时。
  Future<String> testAi(AiConfig config) async {
    final watch = Stopwatch()..start();
    final names = categories.map((c) => c.name).toList();
    final client = AiClassifierClient(config);
    final AiChoice? choice;
    try {
      final override = _overrideAiCall;
      choice = override == null
          ? await client.classify('奶茶', names)
          : await override(config, '奶茶', names);
    } finally {
      client.close();
    }
    watch.stop();
    final protocol = client.lastProtocol ?? config.primary;
    final route = protocol == AiProtocol.chat ? 'Chat 兜底' : protocol.label;
    final seconds = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    if (choice == null) throw AiException('$route 已连接，但未返回有效分类');
    return '$route 连接正常，「奶茶」→ ${choice.category}（$seconds 秒）';
  }

  static Future<AiChoice?> _defaultAiCall(AiConfig config, String note, List<String> names) async {
    final client = AiClassifierClient(config);
    try {
      return await client.classify(note, names);
    } finally {
      client.close();
    }
  }

  // ---------- 趋势 ----------

  /// [month] 只影响月视图，不传时取本期。周视图始终是本周。
  Future<TrendData> trend(TrendMode mode, {Period? month}) async {
    final now = clock();
    final today = dateOnly(now);
    late DateTime start, end, prevStart, prevEnd;
    late String title, rangeLabel;
    int? budget;
    final xLabels = <int, String>{};
    final history = <HistoryBar>[];
    final period = mode == TrendMode.month ? month ?? currentPeriod : currentPeriod;
    final ongoing = period == currentPeriod;
    final schedule = await repo.budgetSchedule();

    if (mode == TrendMode.month) {
      start = period.start;
      end = period.end;
      prevStart = period.previous.start;
      prevEnd = period.previous.end;
      title = ongoing ? '本月累计支出' : '${period.shortLabel}累计支出';
      final last = today.isBefore(end) ? today : end.subtract(const Duration(days: 1));
      rangeLabel = '${start.month}月${start.day}日 – ${last.month}月${last.day}日';
      final days = period.days;
      for (final i in {0, 9, 19, days - 1}) {
        if (i < days) xLabels[i] = '${period.dayAt(i).day}日';
      }
      var first = period;
      for (var i = 1; i < 6; i++) {
        first = first.previous;
      }
      final months = await _budgetMonths(first, period.next, schedule);
      budget = months.last.budget;
      for (final m in months) {
        history.add(HistoryBar(m.period.shortLabel, m.spent, m.budget, isCurrent: m.period == currentPeriod));
      }
    } else {
      start = weekStart(now);
      end = start.add(const Duration(days: 7));
      prevStart = start.subtract(const Duration(days: 7));
      prevEnd = start;
      title = '本周累计支出';
      rangeLabel = '${start.month}月${start.day}日 – ${end.subtract(const Duration(days: 1)).month}月'
          '${end.subtract(const Duration(days: 1)).day}日';
      final periodBudget = await effectiveBudget(period, schedule: schedule);
      if (periodBudget != null) budget = (periodBudget * 7 / period.days).round();
      for (var i = 0; i < 7; i++) {
        xLabels[i] = '周${weekdayNames[i]}';
      }
      final bars = <HistoryBar>[];
      var ws = start;
      for (var i = 0; i < 8; i++) {
        final we = ws.add(const Duration(days: 7));
        bars.add(HistoryBar('${ws.month}/${ws.day}', await repo.totalBetween(ws, we), budget,
            isCurrent: i == 0));
        ws = ws.subtract(const Duration(days: 7));
      }
      history.addAll(bars.reversed);
    }

    final days = daysBetween(start, end);
    final prevDays = daysBetween(prevStart, prevEnd);
    final elapsed = (daysBetween(start, today) + 1).clamp(0, days);
    final elapsedEnd = DateTime(start.year, start.month, start.day + elapsed);
    final daily = await repo.dailyTotals(start, elapsedEnd);
    final prevDaily = await repo.dailyTotals(prevStart, prevEnd);

    final current = <int>[];
    final labels = <String>[];
    var sum = 0;
    for (var i = 0; i < elapsed; i++) {
      final d = DateTime(start.year, start.month, start.day + i);
      sum += daily[d] ?? 0;
      current.add(sum);
      labels.add('${d.month}月${d.day}日');
    }
    final previous = <int>[];
    var prevSum = 0;
    for (var i = 0; i < prevDays; i++) {
      final d = DateTime(prevStart.year, prevStart.month, prevStart.day + i);
      prevSum += prevDaily[d] ?? 0;
      previous.add(prevSum);
    }
    final sameDays = elapsed == 0
        ? 0
        : previous.isEmpty
            ? 0
            : previous[(elapsed - 1).clamp(0, previous.length - 1)];
    final projected = elapsed == 0 || !ongoing ? null : (sum / elapsed * days).round();

    // 分类变化：本期至今 vs 上期同样天数。
    final sameEnd = DateTime(prevStart.year, prevStart.month, prevStart.day + elapsed);
    final curCats = await repo.categoryTotals(start, elapsedEnd);
    final prevCats = await repo.categoryTotals(prevStart, sameEnd.isAfter(prevEnd) ? prevEnd : sameEnd);
    final changes = <CategoryChange>[
      for (final id in {...curCats.keys, ...prevCats.keys})
        CategoryChange(id, curCats[id] ?? 0, prevCats[id] ?? 0),
    ]..sort((a, b) => b.current.compareTo(a.current));

    return TrendData(
      mode: mode,
      start: start,
      end: elapsedEnd,
      title: title,
      rangeLabel: rangeLabel,
      days: days,
      current: current,
      previous: previous,
      xLabels: xLabels,
      budget: budget,
      projected: projected,
      spent: sum,
      previousSameDays: sameDays,
      history: history,
      categoryChanges: changes.where((c) => c.current > 0 || c.previous > 0).take(6).toList(),
      currentDayLabels: labels,
    );
  }
}
