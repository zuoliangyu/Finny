import 'package:flutter/foundation.dart' show ChangeNotifier;

import '../core/budget_calc.dart';
import '../core/classifier.dart';
import '../core/money.dart';
import '../core/period.dart';
import '../data/models.dart';
import '../data/repository.dart';
import '../data/subscription_model.dart';
import '../data/subscription_repository.dart';
import '../services/ai_client.dart';
import '../services/settings_store.dart';
import '../services/sync_controller.dart';

enum TrendMode { week, month }

class HistoryBar {
  const HistoryBar(this.label, this.total, this.budget, {this.isCurrent = false});
  final String label;
  final int total;
  final int? budget;
  final bool isCurrent;
}

class CategoryChange {
  const CategoryChange(this.categoryId, this.current, this.previous);
  final int categoryId;
  final int current;
  final int previous;

  /// 相对上期同期的变化比例；上期为 0 时为 null。
  double? get ratio => previous == 0 ? null : (current - previous) / previous;
}

/// 趋势页需要的全部数据。所有金额单位为分。
class TrendData {
  const TrendData({
    required this.mode,
    required this.start,
    required this.end,
    required this.title,
    required this.rangeLabel,
    required this.days,
    required this.current,
    required this.previous,
    required this.xLabels,
    required this.budget,
    required this.projected,
    required this.spent,
    required this.previousSameDays,
    required this.history,
    required this.categoryChanges,
    required this.currentDayLabels,
  });

  final TrendMode mode;
  final DateTime start;
  /// 已统计账单的结束时间（不含）。
  final DateTime end;
  final String title;
  final String rangeLabel;

  /// 本期总天数（横轴长度）。
  final int days;

  /// 本期到今天为止的每日累计。
  final List<int> current;

  /// 上期整期的每日累计。
  final List<int> previous;
  final Map<int, String> xLabels;

  /// 本期预算（周视图按月预算折算），未设置为 null。
  final int? budget;
  final int? projected;
  final int spent;

  /// 上期同样天数时的累计，用于「比上期同期」。
  final int previousSameDays;
  final List<HistoryBar> history;
  final List<CategoryChange> categoryChanges;

  /// 每个点的日期文字，用于悬停提示。
  final List<String> currentDayLabels;

  double? get changeVsPrevious =>
      previousSameDays == 0 ? null : (spent - previousSameDays) / previousSameDays;
}

/// 全局状态：持有数据库、设置和首页数据，变化时通知界面刷新。
class AppState extends ChangeNotifier {
  AppState({
    required this.repo,
    required this.settingsStore,
    SubscriptionRepository? subscriptionRepo,
    DateTime Function()? clock,
    Future<AiChoice?> Function(AiConfig config, String note, List<String> names)? aiCall,
  })  : clock = clock ?? DateTime.now,
        _aiCall = aiCall ?? _defaultAiCall,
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
  final Future<AiChoice?> Function(AiConfig config, String note, List<String> names) _aiCall;

  AppSettings settings = const AppSettings();
  List<Category> categories = const [];
  List<LearnedMapping> learned = const [];
  List<Subscription> subscriptions = const [];

  late Period selectedPeriod;
  List<Txn> txns = const [];
  BudgetStatus? status;
  bool loaded = false;

  /// 首页当前周期的基础预算（不含顺延），用于预算页回显。
  int? baseBudget;
  int carry = 0;

  Period get currentPeriod => Period.containing(clock(), settings.startDay);
  bool get viewingCurrent => selectedPeriod == currentPeriod;

  Category categoryById(int id) => categories.firstWhere(
        (c) => c.id == id,
        orElse: () => categories.firstWhere((c) => c.isFallback),
      );

  Future<void> init() async {
    settings = await settingsStore.load();
    selectedPeriod = currentPeriod;
    await _reloadMeta();
    await refreshSubscriptions();
    loaded = true;
    notifyListeners();
  }

  Future<void> _reloadMeta() async {
    categories = await repo.categories();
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
    notifyListeners();
  }

  Future<BudgetStatus> statusFor(Period period) async {
    final now = clock();
    final today = dateOnly(now);
    final spent = await repo.totalBetween(period.start, period.end);
    final spentToday = period.contains(now)
        ? await repo.totalBetween(today, today.add(const Duration(days: 1)))
        : 0;
    final budget = await effectiveBudget(period);
    return BudgetCalculator.compute(
      period: period,
      budget: budget,
      spent: spent,
      spentToday: spentToday,
      now: now,
    );
  }

  /// 本期可用预算：设置的金额 + （开启顺延时）上期结余。
  Future<int?> effectiveBudget(Period period) async {
    final base = await repo.budgetFor(period.key);
    if (period == selectedPeriod) baseBudget = base;
    if (base == null) {
      if (period == selectedPeriod) carry = 0;
      return null;
    }
    var extra = 0;
    if (settings.rollover) {
      final prev = period.previous;
      extra = BudgetCalculator.carryOver(
        previousBudget: await repo.budgetFor(prev.key),
        previousSpent: await repo.totalBetween(prev.start, prev.end),
      );
    }
    if (period == selectedPeriod) carry = extra;
    return base + extra;
  }

  Future<void> selectPeriod(Period period) async {
    selectedPeriod = period;
    await reload();
  }

  /// 可切换的周期：从最早一笔账到当前周期，最近的在前。
  Future<List<Period>> periodOptions() async {
    final earliest = await repo.earliestTxnTime();
    final result = <Period>[];
    var p = currentPeriod;
    final stop = earliest == null ? p : Period.containing(earliest, settings.startDay);
    while (result.length < 36) {
      result.add(p);
      if (!p.start.isAfter(stop.start)) break;
      p = p.previous;
    }
    return result;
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

  Future<CategorySuggestion> suggest(String note, {bool allowAi = true}) async {
    final frequent = await repo.frequentCategoryIds(now: clock());
    final local = LocalClassifier(
      categories: categories,
      learned: {for (final m in learned) m.key: m.categoryId},
    );
    final config = AiConfig(
      baseUrl: settings.aiBaseUrl,
      apiKey: settings.aiKey,
      model: settings.aiModel,
    );
    final names = categories.map((c) => c.name).toList();
    final pipeline = SuggestionPipeline(
      local: local,
      frequentCategoryIds: frequent,
      aiOnlyWhenLocalMisses: settings.aiOnlyWhenLocalMisses,
      ai: allowAi && settings.aiConfigured ? (n) => _aiCall(config, n, names) : null,
    );
    return pipeline.suggest(note);
  }

  /// 保存一笔账，返回需要提示的预算提醒。
  Future<List<String>> save(TxnDraft draft) async {
    final now = clock();
    final current = currentPeriod;
    final before = await statusFor(current);
    await repo.saveTxn(draft, now: now);
    if (draft.note.trim().isNotEmpty && draft.classSource != ClassSource.fallback) {
      await repo.learn(draft.note, draft.categoryId, now: now);
    }
    learned = await repo.learnedMappings();
    final after = await statusFor(current);
    await reload();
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

  Future<void> deleteTxn(int id) async {
    await repo.deleteTxn(id);
    await reload();
  }

  // ---------- 预算与设置 ----------

  Future<void> setBudget(int amount) async {
    await repo.setBudget(currentPeriod.key, amount);
    await reload();
  }

  Future<void> updateSettings(AppSettings next) async {
    final startDayChanged = next.startDay != settings.startDay;
    settings = next;
    await settingsStore.save(next);
    if (startDayChanged) selectedPeriod = currentPeriod;
    await reload();
  }

  Future<List<({Period period, int spent, int? budget})>> pastPeriods({int count = 6}) async {
    final result = <({Period period, int spent, int? budget})>[];
    final earliest = await repo.earliestTxnTime();
    if (earliest == null) return result;
    var p = currentPeriod.previous;
    while (result.length < count && !p.end.isBefore(earliest)) {
      result.add((
        period: p,
        spent: await repo.totalBetween(p.start, p.end),
        budget: await effectiveBudget(p),
      ));
      p = p.previous;
    }
    return result;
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

  /// 「测试连接」：用固定的一句话跑一次分类，返回结果和耗时。
  Future<String> testAi(AiConfig config) async {
    final watch = Stopwatch()..start();
    final names = categories.map((c) => c.name).toList();
    final choice = await _aiCall(config, '奶茶', names);
    watch.stop();
    final seconds = (watch.elapsedMilliseconds / 1000).toStringAsFixed(1);
    if (choice == null) return '接口可用，但回复里没有列表中的分类（$seconds 秒）';
    return '连接正常，「奶茶 18」→ ${choice.category}（$seconds 秒）';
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

  Future<TrendData> trend(TrendMode mode) async {
    final now = clock();
    final today = dateOnly(now);
    late DateTime start, end, prevStart, prevEnd;
    late String title, rangeLabel;
    int? budget;
    final xLabels = <int, String>{};
    final history = <HistoryBar>[];
    final period = currentPeriod;
    final periodBudget = await effectiveBudget(period);

    if (mode == TrendMode.month) {
      start = period.start;
      end = period.end;
      prevStart = period.previous.start;
      prevEnd = period.previous.end;
      title = '本月累计支出';
      final last = today.isBefore(end) ? today : end.subtract(const Duration(days: 1));
      rangeLabel = '${start.month}月${start.day}日 – ${last.month}月${last.day}日';
      budget = periodBudget;
      final days = period.days;
      for (final i in {0, 9, 19, days - 1}) {
        if (i < days) xLabels[i] = '${period.dayAt(i).day}日';
      }
      var p = period;
      final bars = <HistoryBar>[];
      for (var i = 0; i < 6; i++) {
        bars.add(HistoryBar(
          p.shortLabel,
          await repo.totalBetween(p.start, p.end),
          await effectiveBudget(p),
          isCurrent: i == 0,
        ));
        p = p.previous;
      }
      history.addAll(bars.reversed);
    } else {
      start = weekStart(now);
      end = start.add(const Duration(days: 7));
      prevStart = start.subtract(const Duration(days: 7));
      prevEnd = start;
      title = '本周累计支出';
      rangeLabel = '${start.month}月${start.day}日 – ${end.subtract(const Duration(days: 1)).month}月'
          '${end.subtract(const Duration(days: 1)).day}日';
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
    final projected = elapsed == 0 ? null : (sum / elapsed * days).round();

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
