@TestOn('vm')
library;

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/period.dart';
import 'package:finny/core/trend_data.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/entry/entry_sheet.dart';
import 'package:finny/ui/search/search_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final _now = DateTime(2026, 12, 19, 12);

void main() {
  sqfliteFfiInit();
  late Repository repo;
  late List<Category> categories;
  late int food;

  setUp(() async {
    final db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
    repo = Repository(db);
    categories = await repo.categories();
    food = categories.firstWhere((c) => c.name == '餐饮').id;
  });

  tearDown(() => repo.db.close());

  Future<void> add(DateTime time, String note, int amount, int category) async {
    await repo.saveTxn(TxnDraft(
      time: time,
      note: note,
      amount: amount,
      categoryId: category,
      classSource: ClassSource.manual,
    ));
  }

  test('全部时间按备注、分类名或精确金额搜索，特殊字符按字面匹配', () async {
    await add(DateTime(2026, 11), 'A_咖啡 50%', 1250, food);
    await add(_now, '早饭', 11250, food);
    for (final text in ['a_咖', '%', '¥12.5', ' 12.50 元 ']) {
      expect((await repo.searchTxns(query: text)).single.amount, 1250);
    }
    expect((await repo.searchTxns(query: '餐')).map((t) => t.amount), [11250, 1250]);
    expect(await repo.searchTxns(query: '12'), isEmpty);
    expect(await repo.searchTxns(query: '999999999999999999999'), isEmpty);
    expect(await repo.searchTxns(), hasLength(2));
  });

  test('趋势分类明细与统计使用相同的日期边界，排除未来记录和其他分类', () async {
    await add(DateTime(2026, 12), '早餐', 1000, food);
    await add(_now, '午餐', 2000, food);
    await add(_now, '餐具', 500, categories.last.id);
    await add(DateTime(2026, 12, 20), '晚餐', 3500, food);
    final state = AppState(repo: repo, settingsStore: MemorySettingsStore(), clock: () => _now);
    await state.init();
    final trend = await state.trend(TrendMode.month);
    final rows = await repo.searchTxns(
      range: (start: trend.start, end: trend.end),
      categoryId: food,
      query: '餐',
    );
    expect(rows.map((t) => t.note), ['午餐', '早餐']);
    expect(rows.fold<int>(0, (sum, t) => sum + t.amount),
        trend.categoryChanges.firstWhere((c) => c.categoryId == food).current);
    state.dispose();
  });

  testWidgets('搜索停顿后才刷新结果，连续输入不会每字查一次', (tester) async {
    final db = await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    final widgetRepo = Repository(db);
    final foodId = (await widgetRepo.categories()).firstWhere((c) => c.name == '餐饮').id;
    for (final (note, amount) in [('地铁', 400), ('午饭', 3500)]) {
      await widgetRepo.saveTxn(TxnDraft(
        time: _now,
        note: note,
        amount: amount,
        categoryId: foodId,
        classSource: ClassSource.manual,
      ));
    }
    final state = AppState(repo: widgetRepo, settingsStore: MemorySettingsStore(), clock: () => _now);
    await state.init();
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: SearchPage(state: state)));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 笔'), findsOneWidget);
    expect(find.text('地铁'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '午');
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('2 笔'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '午饭');
    await tester.pump(const Duration(milliseconds: 100));
    // 停笔还不到 180ms，仍是完整结果，上一次的待查已取消。
    expect(find.textContaining('2 笔'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 笔'), findsOneWidget);
    expect(find.text('地铁'), findsNothing);

    state.dispose();
    await db.close();
  });

  testWidgets('再记一笔保留内容，确认后才以当前时间新增手动记录', (tester) async {
    final state = _CaptureState(repo);
    state.categories = categories;
    final old = Txn(
      id: 12,
      time: DateTime(2026, 11),
      note: '周末午饭',
      amount: 1234,
      categoryId: food,
      origin: EntryOrigin.subscription,
      classSource: ClassSource.rule,
    );
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: EntrySheet(state: state, existing: old))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('再记一笔'));
    await tester.pumpAndSettle();
    expect(state.saved, isNull);
    expect(find.text('删除'), findsNothing);
    expect(find.text('新增记录'), findsOneWidget);
    await tester.tap(find.byType(FilledButton));
    await tester.pumpAndSettle();
    final saved = state.saved!;
    expect(saved.id, isNull);
    expect(saved.origin, EntryOrigin.manual);
    expect(saved.classSource, ClassSource.manual);
    expect(saved.time, _now);
    expect((saved.note, saved.amount, saved.categoryId), (old.note, old.amount, old.categoryId));
    state.dispose();
  });
}

class _CaptureState extends AppState {
  _CaptureState(Repository repo) : super(repo: repo, settingsStore: MemorySettingsStore(), clock: () => _now);

  TxnDraft? saved;

  @override
  Future<BudgetStatus> statusFor(Period period) async =>
      BudgetStatus(period: period, budget: null, spent: 0, isCurrent: true);

  @override
  Future<List<String>> save(TxnDraft draft) async {
    saved = draft;
    return [];
  }
}
