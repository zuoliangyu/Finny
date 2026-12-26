@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:finny/app.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/core/version.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/home/home_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _SlowState extends AppState {
  _SlowState(Repository repo)
      : super(repo: repo, settingsStore: MemorySettingsStore(), clock: () => DateTime(2026, 12, 20, 13));

  Completer<void>? gate;

  @override
  Future<CategorySuggestion> suggest(String note, {bool allowAi = true}) async {
    await gate?.future;
    return super.suggest(note, allowAi: allowAi);
  }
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

  Future<void> start(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(375, 667);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
  }

  Future<void> submit(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
  }

  test('应用内显示的版本号与 pubspec 一致', () {
    final line = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:'));
    expect(line.substring(8).trim(), appVersion);
  });

  testWidgets('空着点加号打开空白面板，备注保存前会先分类', (tester) async {
    await start(tester);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    final amount = find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)).first;
    expect(tester.widget<TextField>(amount).controller!.text, isEmpty);
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(amount, '35');
    await tester.enterText(
        find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)).last, '午饭');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.txns.single.amount, 3500);
    expect(state.categoryById(state.txns.single.categoryId).name, '餐饮');
  });

  testWidgets('分类太慢时可以不等，直接按当前分类保存', (tester) async {
    await start(tester);
    state.gate = Completer<void>();
    await submit(tester, '午饭 35');
    await tester.tap(find.text('保存'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('正在分类…'), findsWidgets);
    expect(find.textContaining('不等了'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(state.txns, isEmpty);
    await tester.tap(find.textContaining('不等了'));
    await tester.pumpAndSettle();
    expect(state.txns.single.amount, 3500);
    state.gate!.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('等分类时返回要先确认，继续留下后可再次保存', (tester) async {
    await start(tester);
    state.gate = Completer<void>();
    await submit(tester, '午饭 35');
    await tester.tap(find.text('保存'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('还没有保存，放弃这笔？'), findsOneWidget);
    // 确认框开着时分类返回，不能替用户保存，也不能误关弹窗。
    state.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.text('还没有保存，放弃这笔？'), findsOneWidget);
    expect(state.txns, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(state.txns, hasLength(1));
  });

  testWidgets('新账单没改过可直接关闭，改过备注要确认', (tester) async {
    await start(tester);
    await submit(tester, '午饭 35');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    await submit(tester, '午饭 35');
    await tester.enterText(
        find.descendant(of: find.byType(BottomSheet), matching: find.byType(TextField)).last, '和同事午饭');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('放弃这笔？'), findsOneWidget);
    await tester.tap(find.text('放弃'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(state.txns, isEmpty);
  });

  testWidgets('提示条不遮挡输入栏', (tester) async {
    await start(tester);
    await submit(tester, '午饭');
    expect(find.textContaining('没识别到金额'), findsOneWidget);
    final bar = tester.getRect(find.descendant(of: find.byType(SnackBar), matching: find.byType(Material)).first);
    expect(bar.bottom, lessThanOrEqualTo(tester.getRect(find.byType(TextField)).top));
  });

  testWidgets('弹出键盘后问答面板的月份和收起按钮仍然可见', (tester) async {
    await start(tester);
    await tester.tap(find.text('问 AI'));
    await tester.pumpAndSettle();
    for (final keyboard in [300.0, 480.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getRect(find.byTooltip('收起对话')).top, greaterThanOrEqualTo(0));
      expect(tester.getRect(find.byType(TextField)).bottom, lessThanOrEqualTo(667 - keyboard));
    }
  });

  testWidgets('设置页显示版本号', (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.textContaining('Finny 0.'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.textContaining('Finny ${appVersion.split('+').first}'), findsOneWidget);
    expect(find.byType(PageList), findsOneWidget);
  });

  testWidgets('切换深浅色后导航栏样式跟着更新，且不叠系统对比度遮罩', (tester) async {
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    await start(tester);
    for (final dark in [false, true, false]) {
      tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
      await tester.pumpAndSettle();
      final region = find.ancestor(
        of: find.byType(HomePage),
        matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      expect(region, findsOneWidget);
      final style = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(region).value;
      final bg = dark ? FinnyColors.dark.bg : FinnyColors.light.bg;
      expect(style.systemNavigationBarContrastEnforced, isFalse);
      expect(style.systemNavigationBarColor, bg);
      expect(style.systemNavigationBarDividerColor, bg);
      expect(style.systemNavigationBarIconBrightness, dark ? Brightness.light : Brightness.dark);
    }
  });
}
