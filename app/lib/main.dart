import 'dart:io';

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
  final portable = Platform.isWindows ? portableDirectory(Platform.resolvedExecutable) : null;
  try {
    if (portable != null) await PortableWindowsPaths.activate(portable);
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final db = await FinnyDatabase.open(factory, p.join(dir.path, 'finny.db'));
    final state = AppState(
      repo: Repository(db),
      settingsStore: DeviceSettingsStore(
        portableFile: portable == null ? null : File(p.join(dir.path, 'settings.json')),
      ),
    );
    await state.init();
    runApp(FinnyApp(state: state));
  } catch (error) {
    if (portable == null) rethrow;
    // 便携目录不可写时不能悄悄改用安装版的账本。
    final hint = error is FormatException
        ? '请检查 settings.json 是否损坏。'
        : '请完整解压到可写目录，确认账本未被占用后重试。';
    runApp(MaterialApp(
      title: 'Finny 便携版',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(body: Center(child: Padding(
        padding: const EdgeInsets.all(28),
        child: SelectableText('无法打开便携版数据。$hint\n\n${portable.path}'),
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
      title: 'Finny',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomePage(state: state),
    );
  }
}
