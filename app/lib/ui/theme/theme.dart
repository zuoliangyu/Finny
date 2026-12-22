import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

/// 语义色板。中性灰负责层次，绿色是唯一强调色，红橙只表示超支和待处理。
class FinnyColors extends ThemeExtension<FinnyColors> {
  const FinnyColors({
    required this.bg,
    required this.surface,
    required this.muted,
    required this.line,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.accent,
    required this.accentSoft,
    required this.onAccent,
    required this.red,
    required this.orange,
    required this.orangeText,
    required this.prev,
  });

  static const light = FinnyColors(
    bg: Color(0xFFFAFAF9),
    surface: Color(0xFFFFFFFF),
    muted: Color(0xFFF2F2F0),
    line: Color(0xFFE7E7E4),
    ink: Color(0xFF1F1F1D),
    ink2: Color(0xFF5F5F5B),
    ink3: Color(0xFF71716C),
    accent: Color(0xFF2F7D5B),
    accentSoft: Color(0xFFE9F3EE),
    onAccent: Color(0xFFFFFFFF),
    red: Color(0xFFC2413A),
    orange: Color(0xFFD9822B),
    orangeText: Color(0xFF96560F),
    prev: Color(0xFFBDBDB8),
  );

  static const dark = FinnyColors(
    bg: Color(0xFF191919),
    surface: Color(0xFF202020),
    muted: Color(0xFF2B2B2A),
    line: Color(0xFF343433),
    ink: Color(0xFFE8E8E6),
    ink2: Color(0xFFB0B0AB),
    ink3: Color(0xFF969691),
    accent: Color(0xFF63B88F),
    accentSoft: Color(0xFF23352C),
    onAccent: Color(0xFF10201A),
    red: Color(0xFFE9837A),
    orange: Color(0xFFE0A15A),
    orangeText: Color(0xFFE3AE72),
    prev: Color(0xFF62625E),
  );

  /// 页面底色、卡片、次级填充、分割线。
  final Color bg, surface, muted, line;

  /// 正文、次要文字、辅助说明。
  final Color ink, ink2, ink3;
  final Color accent, accentSoft, onAccent;
  final Color red, orange, orangeText;

  /// 图表里的上期曲线。
  final Color prev;

  @override
  FinnyColors copyWith() => this;

  @override
  FinnyColors lerp(FinnyColors? other, double t) => other == null || t < 0.5 ? this : other;
}

extension FinnyTheme on BuildContext {
  FinnyColors get colors => Theme.of(this).extension<FinnyColors>() ?? FinnyColors.light;

  /// 辅助说明文字。
  TextStyle get caption => TextStyle(fontSize: 12, height: 1.5, color: colors.ink3);
}

/// 圆角只用三档：标签、控件、容器。
const radiusTag = 6.0;
const radiusControl = 8.0;
const radiusCard = 12.0;

/// 各平台的系统字体。为空时按 [fontFallback] 依次查找。
final fontFamily = Platform.isWindows
    ? 'Segoe UI'
    : Platform.isMacOS
        ? '.AppleSystemUIFont'
        : Platform.isIOS ? 'CupertinoSystemText' : null;
const fontFallback = [
  'Microsoft YaHei UI', 'Microsoft YaHei', 'PingFang SC',
  // Linux 先用桌面自带的西文字体，中文再落到思源黑体或文泉驿。
  'Ubuntu', 'Cantarell', 'Noto Sans', 'DejaVu Sans', 'Noto Sans CJK SC', 'Source Han Sans SC', 'WenQuanYi Micro Hei',
];

/// 数字用等宽数字，金额上下对齐。
const numStyle = TextStyle(fontFeatures: [FontFeature.tabularFigures()]);

/// 卡片和分组标题。
const titleStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w600);

ThemeData buildTheme([Brightness brightness = Brightness.light]) {
  final c = brightness == Brightness.dark ? FinnyColors.dark : FinnyColors.light;
  final scheme = ColorScheme.fromSeed(seedColor: FinnyColors.light.accent, brightness: brightness).copyWith(
    primary: c.accent,
    onPrimary: c.onAccent,
    secondaryContainer: c.muted,
    onSecondaryContainer: c.ink,
    surface: c.surface,
    onSurface: c.ink,
    onSurfaceVariant: c.ink2,
    surfaceTint: Colors.transparent,
    outline: c.line,
    outlineVariant: c.line,
    error: c.red,
  );
  final control = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radiusControl));
  final buttonText = TextStyle(fontSize: 14, fontWeight: FontWeight.w600, fontFamily: fontFamily, fontFamilyFallback: fontFallback);
  const buttonPadding = EdgeInsets.symmetric(horizontal: 14, vertical: 10);
  OutlineInputBorder border(Color color, [double width = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusControl),
        borderSide: BorderSide(color: color, width: width),
      );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.surface,
    fontFamily: fontFamily,
    fontFamilyFallback: fontFallback,
    splashFactory: NoSplash.splashFactory,
    highlightColor: c.ink.withValues(alpha: 0.05),
    hoverColor: c.ink.withValues(alpha: 0.04),
    extensions: [c],
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: c.ink, displayColor: c.ink),
    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: c.ink,
        fontFamily: fontFamily,
        fontFamilyFallback: fontFallback,
      ),
    ),
    dividerTheme: DividerThemeData(color: c.line, space: 1, thickness: 1),
    iconTheme: IconThemeData(color: c.ink2, size: 20),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.accent,
        foregroundColor: c.onAccent,
        shape: control,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.ink,
        side: BorderSide(color: c.line),
        shape: control,
        padding: buttonPadding,
        textStyle: buttonText,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.ink2,
        shape: control,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        textStyle: buttonText.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: c.ink2, iconSize: 20, shape: control),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        shape: WidgetStatePropertyAll(control),
        side: WidgetStatePropertyAll(BorderSide(color: c.line)),
        textStyle: WidgetStatePropertyAll(buttonText),
        backgroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.muted : c.surface),
        foregroundColor: WidgetStateProperty.resolveWith(
            (s) => s.contains(WidgetState.selected) ? c.ink : c.ink3),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? c.accent : c.prev),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      side: BorderSide(color: c.prev, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: c.ink2,
      selectedColor: c.ink,
      titleTextStyle: base.textTheme.bodyMedium!.copyWith(fontSize: 14, color: c.ink),
      subtitleTextStyle: base.textTheme.bodySmall!.copyWith(fontSize: 12, height: 1.5, color: c.ink3),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: c.surface,
      elevation: 8,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusCard),
        side: BorderSide(color: c.line),
      ),
      titleTextStyle: base.textTheme.titleMedium!.copyWith(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink),
      contentTextStyle: base.textTheme.bodyMedium!.copyWith(fontSize: 14, height: 1.6, color: c.ink2),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(radiusCard))),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: const Color(0xFF2B2B2A),
      contentTextStyle: base.textTheme.bodyMedium!.copyWith(fontSize: 14, color: Colors.white),
      actionTextColor: FinnyColors.dark.accent,
      shape: control,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      hintStyle: TextStyle(color: c.ink3),
      labelStyle: TextStyle(color: c.ink3),
      border: border(c.line),
      enabledBorder: border(c.line),
      disabledBorder: border(c.line),
      focusedBorder: border(c.accent, 1.5),
    ),
  );
}
