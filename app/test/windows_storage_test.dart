@TestOn('windows')
library;

import 'dart:io';

import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/backup_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/services/windows_storage.dart';
import 'package:finny/state/app_state.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  test('无标记沿用安装版设置，便携版跟随 exe 移动且不串用普通设置', () async {
    final root = await Directory.systemTemp.createTemp('finny-portable-');
    final original = PathProviderPlatform.instance;
    addTearDown(() async {
      PathProviderPlatform.instance = original;
      await root.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({'start_day': 7});
    FlutterSecureStorage.setMockInitialValues({});
    final installed = DeviceSettingsStore();
    final folder = await Directory(p.join(root.path, 'Finny 便携版')).create();
    final exe = p.join(folder.path, 'finny.exe');
    expect(portableDirectory(exe), isNull);
    expect((await installed.load()).startDay, 7);

    await File(p.join(folder.path, 'Finny.portable')).create();
    final data = portableDirectory(exe)!;
    await PortableWindowsPaths.activate(data);
    expect((await getApplicationSupportDirectory()).path, p.join(folder.path, 'UserData'));
    final prefs = File(p.join(data.path, 'settings.json'));
    final portable = DeviceSettingsStore(portableFile: prefs);
    expect((await portable.load()).startDay, 1);
    await portable.save(const AppSettings(startDay: 3, aiModel: 'local-model', aiKey: 'test-only-key'));
    await portable.saveBudget(const AppSettings(startDay: 12, rollover: true));
    expect(await prefs.readAsString(), isNot(contains('test-only-key')));
    expect((await installed.load()).startDay, 7);

    final db = await FinnyDatabase.open(databaseFactoryFfi, p.join(data.path, 'finny.db'));
    final state = AppState(repo: Repository(db), settingsStore: portable);
    try {
      await state.init();
      await state.setBudget(20000);
      await BackupService(state).saveBeforeImport();
    } finally {
      state.dispose();
      await db.close();
    }

    final moved = await folder.rename(p.join(root.path, '迁移后'));
    final newData = portableDirectory(p.join(moved.path, 'finny.exe'))!;
    await PortableWindowsPaths.activate(newData);
    expect(await File(p.join(newData.path, 'finny-before-import.json')).exists(), isTrue);
    final settings = await DeviceSettingsStore(portableFile: File(p.join(newData.path, 'settings.json'))).load();
    expect(settings.startDay, 12);
    expect(settings.rollover, isTrue);
    expect(settings.aiModel, 'local-model');
    final reopened = await FinnyDatabase.open(databaseFactoryFfi, p.join(newData.path, 'finny.db'));
    try {
      expect((await reopened.query('budget_changes')).single['amount'], 20000);
    } finally {
      await reopened.close();
    }
  });
}
