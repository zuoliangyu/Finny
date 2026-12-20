import 'dart:io' show Platform;

import 'package:material_ui/material_ui.dart';

bool isWideWindows(BuildContext context) =>
    Platform.isWindows && MediaQuery.sizeOf(context).width >= 900;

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

/// 圆角白卡片。
class FCard extends StatelessWidget {
  const FCard({super.key, required this.child, this.padding = const EdgeInsets.all(18)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: FinnyColors.card,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Padding(padding: padding, child: child),
        ),
      );
}

/// 名称和原始单字都匹配才显示内置图标，保留自定义文字和 emoji。
const categorySymbols = <String, ({String letter, IconData glyph})>{
  '餐饮': (letter: '餐', glyph: Icons.restaurant_rounded),
  '交通': (letter: '交', glyph: Icons.directions_car_rounded),
  '购物': (letter: '购', glyph: Icons.shopping_bag_rounded),
  '日用': (letter: '日', glyph: Icons.shopping_basket_rounded),
  '娱乐': (letter: '娱', glyph: Icons.sports_esports_rounded),
  '居住': (letter: '住', glyph: Icons.home_rounded),
  '通讯': (letter: '讯', glyph: Icons.phone_in_talk_rounded),
  '医疗': (letter: '医', glyph: Icons.medical_services_rounded),
  '宠物': (letter: '宠', glyph: Icons.pets_rounded),
  '学习': (letter: '学', glyph: Icons.school_rounded),
  '人情': (letter: '情', glyph: Icons.redeem_rounded),
  '其他': (letter: '其', glyph: Icons.widgets_rounded),
};

class CategoryBadge extends StatelessWidget {
  const CategoryBadge({super.key, required this.name, required this.icon, required this.color, this.size = 38});
  final String name;
  final String icon;
  final int color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = Color(color);
    final symbol = categorySymbols[name];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(size * 0.32),
      ),
      child: symbol != null && symbol.letter == icon
          ? Icon(symbol.glyph, color: c, size: size * 0.60)
          : Text(icon, style: TextStyle(fontSize: size * 0.48, height: 1.1, color: c)),
    );
  }
}

/// 分类来源小标签：历史 / 关键词 / AI。
class SourceTag extends StatelessWidget {
  const SourceTag(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = switch (label) {
      'AI' || 'AI 已审' => (FinnyColors.violetSoft, FinnyColors.violet),
      '历史' => (FinnyColors.greenSoft, FinnyColors.green),
      '规则' => (FinnyColors.orangeSoft, FinnyColors.orangeText),
      _ => (FinnyColors.slateSoft, FinnyColors.slate),
    };
    return Container(
      margin: const EdgeInsets.only(left: 5),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(5)),
      child: Text(label, style: TextStyle(fontSize: 10, color: fg, height: 1.3)),
    );
  }
}

/// 桌面窗口较宽时把内容限制在手机宽度内居中。
class Narrow extends StatelessWidget {
  const Narrow({super.key, required this.child, this.maxWidth = 560});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: child,
        ),
      );
}

void showSnack(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 4)));
}
