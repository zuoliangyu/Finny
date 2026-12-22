@TestOn('vm')
library;

import 'dart:async';

import 'package:finny/app.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:finny/ui/trends/trends_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SlowState extends AppState {
  _SlowState(Repository repo)
      : super(repo: repo, settingsStore: MemorySettingsStore(), clock: () => DateTime(2026, 12, 20, 13));

  /// 非空时分类要等它完成。
  Completer<void>? gate;
  bool failSave = false;

  @override
  Future<CategorySuggestion> suggest(String note, {bool allowAi = true}) async {
    await gate?.future;
    return super.suggest(note, allowAi: allowAi);
  }

  @override
  Future<List<String>> save(TxnDraft draft) =>
      failSave ? Future.error(StateError('磁盘已满')) : super.save(draft);
}

void main() {
  sqfliteFfiInit();
  late _SlowState state;

  setUp(() async {
    state = _SlowState(Repository(await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath)));
    await state.init();
  });

  tearDown(() async {
    state.dispose();
    await state.repo.db.close();
  });

  int category(String name) => state.categories.firstWhere((c) => c.name == name).id;

  Future<void> start(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> type(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  }

  testWidgets('分类没返回时按回车会等待，不会误记到「其他」', (tester) async {
    await start(tester);
    state.gate = Completer<void>();
    await type(tester, '午饭 35');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 100));
    expect(state.txns, isEmpty);
    expect(find.widgetWithText(FilledButton, '正在分类…'), findsOneWidget);
    state.gate!.complete();
    await tester.pumpAndSettle();
    expect(state.txns.single.categoryId, category('餐饮'));
  });

  testWidgets('保存失败时说明原因，按钮可以再次点击', (tester) async {
    await start(tester);
    state.failSave = true;
    await type(tester, '午饭 35');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保存失败'), findsOneWidget);
    state.failSave = false;
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.txns, hasLength(1));
  });

  testWidgets('多个数字可一键改选金额，描述跟着更新', (tester) async {
    await start(tester);
    await type(tester, '5999 iPhone 15');
    await tester.tap(find.text('¥15.00'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect((state.txns.single.amount, state.txns.single.note), (1500, '5999 iPhone'));
  });

  testWidgets('记到其他月份时提示去向，可直接查看', (tester) async {
    await start(tester);
    await type(tester, '11月3日 午饭 35');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('已记到 11月3日'), findsOneWidget);
    await tester.tap(find.text('查看'));
    await tester.pumpAndSettle();
    expect(state.selectedPeriod.key, '2026-11');
    expect(find.byType(TxnRow), findsOneWidget);
  });

  testWidgets('删除不再二次确认，可撤销恢复', (tester) async {
    await start(tester);
    await type(tester, '午饭 35');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TxnRow));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(state.txns, isEmpty);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(state.txns.single.note, '午饭');
  });

  testWidgets('收起问答后回到记账，返回键先收起对话', (tester) async {
    await start(tester);
    await tester.tap(find.text('问 AI'));
    await tester.pumpAndSettle();
    expect(find.text('前往设置'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('前往设置'), findsNothing);
    await type(tester, '午饭 35');
    expect(find.text('记一笔'), findsOneWidget);
  });

  testWidgets('趋势跟随所选月份，可翻到上个月，最新一期不能继续后翻', (tester) async {
    await state.selectPeriod(state.currentPeriod.previous);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.dark), home: TrendsPage(state: state)));
    await tester.pumpAndSettle();
    expect(find.text('11月累计支出'), findsOneWidget);
    expect(find.text('月底预计'), findsNothing);
    await tester.tap(find.byTooltip('下个月'));
    await tester.pumpAndSettle();
    expect(find.text('本月累计支出'), findsOneWidget);
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.chevron_right)).onPressed, isNull);
  });

  testWidgets('放大字号的小屏首页不溢出', (tester) async {
    await state.setBudget(1300000);
    await state.repo.saveTxn(TxnDraft(
        amount: 1306200, note: '电脑', categoryId: category('购物'), time: state.clock(), classSource: ClassSource.manual));
    await state.reload();
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await start(tester);
    tester.view.physicalSize = const Size(320, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
