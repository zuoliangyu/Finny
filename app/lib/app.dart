import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:material_ui/material_ui.dart';

import 'package:finny/state/app_state.dart';
import 'package:finny/ui/home/home_page.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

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
      scrollBehavior: const _ScrollBehavior(),
      builder: (context, child) => _systemBars(context, child!),
      home: HomePage(state: state),
    );
  }

  /// 框架默认用黑色导航栏，浅色界面底部会多一条黑边。
  Widget _systemBars(BuildContext context, Widget child) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final icons = dark ? Brightness.light : Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark).copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: context.colors.bg,
        systemNavigationBarDividerColor: context.colors.bg,
        systemNavigationBarIconBrightness: icons,
      ),
      child: child,
    );
  }
}

/// 触屏上拖动列表时收起键盘。iOS 数字键盘没有完成键，只能这样收。
class _ScrollBehavior extends MaterialScrollBehavior {
  const _ScrollBehavior();

  @override
  ScrollViewKeyboardDismissBehavior getKeyboardDismissBehavior(BuildContext context) =>
      isDesktop ? ScrollViewKeyboardDismissBehavior.manual : ScrollViewKeyboardDismissBehavior.onDrag;
}
