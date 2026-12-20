@TestOn('vm')
library;

import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/settings/category_manage_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('默认分类使用不同的图标，小尺寸下保留自定义文字和 emoji', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: Wrap(children: [
      for (final c in defaultCategories) CategoryBadge(name: c.name, icon: c.icon, color: c.color),
      const CategoryBadge(name: '餐饮', icon: '🍜', color: 0xFFC46A24, size: 22),
      const CategoryBadge(name: '聚餐', icon: '餐', color: 0xFFC46A24, size: 24),
    ]))));
    final icons = tester.widgetList<Icon>(find.byType(Icon));
    expect(icons.map((i) => i.icon).toSet(), hasLength(12));
    expect(icons.map((i) => i.color), defaultCategories.map((c) => Color(c.color)));
    expect(find.text('🍜'), findsOneWidget);
    expect(find.text('餐'), findsOneWidget);
  });

  testWidgets('编辑分类实时预览 emoji，清空后恢复默认图标', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 760);
    addTearDown(tester.view.reset);
    final db = await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    final state = AppState(repo: Repository(db), settingsStore: MemorySettingsStore());
    addTearDown(() async {
      state.dispose();
      await db.close();
    });
    await state.init();
    await tester.pumpWidget(MaterialApp(theme: buildTheme(), home: CategoryManagePage(state: state)));
    for (final value in ['🍜', '']) {
      await tester.tap(find.text('餐饮'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).at(1), value);
      await tester.pump();
      final preview = find.descendant(of: find.byType(AlertDialog), matching: find.byType(CategoryBadge));
      expect(find.descendant(of: preview, matching: value.isEmpty ? find.byIcon(Icons.restaurant_rounded) : find.text(value)),
          findsOneWidget);
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(state.categories.first.icon, value.isEmpty ? '餐' : value);
    }
  });
}
