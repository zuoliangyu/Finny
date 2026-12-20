import 'package:material_ui/material_ui.dart';

/// 与原型一致的配色。
class FinnyColors {
  static const bg = Color(0xFFF3F4F1);
  static const card = Color(0xFFFFFFFF);
  static const ink = Color(0xFF1D2320);
  static const ink2 = Color(0xFF5F6863);
  static const ink3 = Color(0xFF9AA39E);
  static const line = Color(0xFFE7EAE6);
  static const track = Color(0xFFEDF0EC);
  static const green = Color(0xFF2F7D5B);
  static const greenSoft = Color(0xFFE6F2EC);
  static const orange = Color(0xFFE0813A);
  static const orangeSoft = Color(0xFFFCEFE3);
  static const orangeText = Color(0xFF9A5420);
  static const red = Color(0xFFD2503F);
  static const violet = Color(0xFF6A5ACD);
  static const violetSoft = Color(0xFFEFEDFB);
  static const slate = Color(0xFF5B6B80);
  static const slateSoft = Color(0xFFEEF1F5);
  static const prev = Color(0xFFB9C0BB);
}

const _fontFallback = ['Microsoft YaHei UI', 'Microsoft YaHei', 'PingFang SC', 'Noto Sans CJK SC'];

/// 数字用等宽数字，金额上下对齐。
const numStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: FinnyColors.green,
    primary: FinnyColors.green,
    surface: FinnyColors.card,
    error: FinnyColors.red,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: FinnyColors.bg,
    fontFamily: 'Segoe UI',
    fontFamilyFallback: _fontFallback,
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: FinnyColors.bg,
      foregroundColor: FinnyColors.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: FinnyColors.ink,
        fontFamily: 'Segoe UI',
        fontFamilyFallback: _fontFallback,
      ),
    ),
    dividerTheme: const DividerThemeData(color: FinnyColors.line, space: 1, thickness: 1),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: FinnyColors.ink,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: FinnyColors.bg,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );
}
