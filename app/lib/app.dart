import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'package:finny/state/app_state.dart';
import 'package:finny/ui/home/home_page.dart';
import 'package:finny/ui/theme/theme.dart';

class FinnyApp extends StatelessWidget {
  const FinnyApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kReleaseMode ? 'Finny' : 'Finny Dev',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      darkTheme: buildTheme(Brightness.dark),
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      home: HomePage(state: state),
    );
  }
}
