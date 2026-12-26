import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:finny/app.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/services/windows_storage.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final DatabaseFactory factory;
  if (Platform.isWindows || Platform.isLinux) {
    sqfliteFfiInit();
    factory = databaseFactoryFfi;
  } else {
    factory = sqflite.databaseFactory;
  }
  Directory? isolated;
  try {
    if (Platform.isWindows) {
      isolated = windowsDataDirectory(Platform.resolvedExecutable,
          development: !kReleaseMode, localAppData: Platform.environment['LOCALAPPDATA']);
      if (isolated != null) await IsolatedWindowsPaths.activate(isolated);
    }
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final db = await FinnyDatabase.open(factory, p.join(dir.path, 'finny.db'));
    final state = AppState(
      repo: Repository(db),
      settingsStore: DeviceSettingsStore(
        settingsFile: isolated == null ? null : File(p.join(dir.path, 'settings.json')),
      ),
    );
    await state.init();
    runApp(FinnyApp(state: state));
  } catch (error) {
    // 任何平台打不开账本都要说明原因。独立目录不可写时也不能回退到正式账本。
    final edition = !kReleaseMode ? '开发版' : isolated != null ? '便携版' : '';
    final hint = error is FormatException
        ? '请检查 settings.json 是否损坏。'
        : error is LedgerTooNewException
            ? '账本由更新版本的 Finny 创建，请升级后再打开。账本没有改动。'
            : error is UnsupportedError
                ? '账本来自早期开发版本，已不再支持。账本没有改动。'
                : '请确认数据目录可写、账本未被占用后重试。';
    runApp(MaterialApp(
      title: 'Finny $edition',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(Brightness.dark),
      home: Scaffold(body: Center(child: Padding(
        padding: const EdgeInsets.all(28),
        child: SelectableText('无法打开$edition数据。$hint\n\n${isolated?.path ?? error}'),
      ))),
    ));
  }
}
