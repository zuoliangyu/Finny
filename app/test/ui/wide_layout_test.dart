@TestOn('vm')
library;

import 'package:finny/app.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  testWidgets('平板底部有手势条时，双栏里的记账面板不多留空白，也不溢出', (tester) async {
    final db = await FinnyDatabase.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    final state = AppState(repo: Repository(db), settingsStore: MemorySettingsStore());
    addTearDown(() async {
      state.dispose();
      await db.close();
    });
    await state.init();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 20);
    tester.view.viewPadding = const FakeViewPadding(top: 24, bottom: 20);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FinnyApp(state: state));
    await tester.pumpAndSettle();
    expect(isWide(tester.element(find.byType(Scaffold))), isTrue);
    await tester.enterText(find.byType(TextField), '午饭 35');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.descendant(of: find.byType(Dialog), matching: find.byType(Material)).first);
    final save = tester.getRect(find.widgetWithText(FilledButton, '保存'));
    expect(panel.bottom - save.bottom, lessThan(24));
    expect(tester.takeException(), isNull);
  });
}
