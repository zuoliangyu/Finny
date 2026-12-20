import 'dart:io';

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'data/database.dart';
import 'data/repository.dart';
import 'services/settings_store.dart';
import 'services/windows_storage.dart';
import 'state/app_state.dart';
import 'ui/home_page.dart';
import 'ui/theme.dart';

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
    if (!Platform.isWindows || (kReleaseMode && isolated == null)) rethrow;
    // 独立目录不可写时也不能回退到正式账本。
    const edition = kReleaseMode ? '便携版' : '开发版';
    final hint = error is FormatException
        ? '请检查 settings.json 是否损坏。'
        : '请确认数据目录可写、账本未被占用后重试。';
    runApp(MaterialApp(
      title: 'Finny $edition',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(body: Center(child: Padding(
        padding: const EdgeInsets.all(28),
        child: SelectableText('无法打开$edition数据。$hint\n\n${isolated?.path ?? '请检查 LOCALAPPDATA'}'),
      ))),
    ));
  }
}

class FinnyApp extends StatelessWidget {
  const FinnyApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kReleaseMode ? 'Finny' : 'Finny Dev',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomePage(state: state),
    );
  }
}
