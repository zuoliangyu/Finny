import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/services.dart' show FilteringTextInputFormatter, TextInputFormatter;
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/data/models.dart';
import 'package:finny/ui/theme/theme.dart';

final isDesktop = Platform.isWindows || Platform.isMacOS || Platform.isLinux;

/// 金额输入只允许数字和小数点。
final List<TextInputFormatter> moneyInputFormatters = [
  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
];

/// 双栏布局。手机横屏虽然够宽但太矮，只有平板和桌面使用。
bool isWide(BuildContext context) {
  final size = MediaQuery.sizeOf(context);
  return size.width >= 900 && (isDesktop || size.shortestSide >= 600);
}

/// 细边框容器，不用阴影。
class FCard extends StatelessWidget {
  const FCard({super.key, required this.child, this.padding = const EdgeInsets.all(16), this.onTap});
  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: context.colors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusCard),
            side: BorderSide(color: context.colors.line),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            canRequestFocus: onTap != null,
            child: Padding(padding: padding, child: child),
          ),
        ),
      );
}

/// 滚动区占满窗口，只把内容限宽居中，鼠标停在两侧空白处也能滚动。
class PageList extends StatelessWidget {
  const PageList({super.key, required this.children, this.maxWidth = 640});
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final side = math.max(16.0, (box.maxWidth - maxWidth) / 2);
        final bottom = MediaQuery.viewPaddingOf(context).bottom;
        return ListView(padding: EdgeInsets.fromLTRB(side, 8, side, 24 + bottom), children: children);
      });
}

/// 分组标题，右侧可放一个操作。
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 40),
        child: Row(children: [
          Expanded(
            child: Text(text,
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: context.colors.ink3)),
          ),
          ?trailing,
        ]),
      );
}

/// 带分割线的一组行。
class RowGroup extends StatelessWidget {
  const RowGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => FCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          for (final (i, child) in children.indexed) ...[if (i > 0) const Divider(), child],
        ]),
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

/// 用户选的颜色在深色背景上提亮，避免看不清。
Color readableColor(BuildContext context, int value) {
  final color = Color(value);
  return Theme.of(context).brightness == Brightness.dark ? Color.lerp(color, Colors.white, 0.35)! : color;
}

class CategoryBadge extends StatelessWidget {
  const CategoryBadge({super.key, required this.name, required this.icon, required this.color, this.size = 32});
  final String name;
  final String icon;
  final int color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = readableColor(context, color);
    final symbol = categorySymbols[name];
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(size / 4),
      ),
      child: symbol != null && symbol.letter == icon
          ? Icon(symbol.glyph, color: c, size: size * 0.56)
          : Text(icon,
              textScaler: TextScaler.noScaling,
              style: TextStyle(fontSize: size * 0.48, height: 1.1, color: c)),
    );
  }
}

/// 记录来源小标签。
class SourceTag extends StatelessWidget {
  const SourceTag(this.label, {super.key});
  final String label;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 6),
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          color: context.colors.muted,
          borderRadius: BorderRadius.circular(radiusTag),
        ),
        child: Text(label, style: TextStyle(fontSize: 11, color: context.colors.ink2, height: 1.4)),
      );
}

/// 首页和查账共用的账单行。
class TxnRow extends StatelessWidget {
  const TxnRow({super.key, required this.txn, required this.category, required this.onTap, this.showDate = false});
  final Txn txn;
  final Category category;
  final VoidCallback onTap;
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final t = txn;
    final hm = '${t.time.hour.toString().padLeft(2, '0')}:${t.time.minute.toString().padLeft(2, '0')}';
    final when = showDate ? '${t.time.year}/${t.time.month}/${t.time.day} $hm' : hm;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(radiusControl),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
        child: Row(children: [
          CategoryBadge(name: category.name, icon: category.icon, color: category.color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(t.note.isEmpty ? category.name : t.note,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
                ),
                if (t.classSource.aiChecked) SourceTag(t.classSource.label),
                if (t.origin == EntryOrigin.subscription) const SourceTag('订阅'),
                if (t.origin == EntryOrigin.imported) const SourceTag('导入'),
              ]),
              const SizedBox(height: 1),
              Text('${category.name} · $when', maxLines: 1, overflow: TextOverflow.ellipsis, style: context.caption),
            ]),
          ),
          const SizedBox(width: 12),
          Text(formatMoney(t.amount),
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600).merge(numStyle)),
        ]),
      ),
    );
  }
}

const _colorNames = <int, String>{
  0xFF2F7D5B: '绿色', 0xFF3B6AA8: '蓝色', 0xFFB8455C: '玫红', 0xFFC46A24: '橙色', 0xFF6A5ACD: '紫色',
  0xFF2D8790: '青色', 0xFFB07D12: '金色', 0xFF5B6B80: '灰蓝', 0xFFA8637D: '粉色', 0xFF7D847F: '灰色',
  0xFF8A6A3C: '棕色', 0xFF4F7C8A: '蓝绿',
};

/// 颜色选择，支持键盘和读屏。
class ColorSwatches extends StatelessWidget {
  const ColorSwatches({super.key, required this.colors, required this.value, required this.onChanged});
  final List<int> colors;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(spacing: 4, runSpacing: 4, children: [
        for (final color in colors)
          Semantics(
            button: true,
            selected: color == value,
            label: _colorNames[color] ?? '颜色',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onChanged(color),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(color: Color(color), shape: BoxShape.circle),
                  child: color == value ? const Icon(Icons.check, size: 15, color: Colors.white) : null,
                ),
              ),
            ),
          ),
      ]);
}

/// 弹层里的错误提示。SnackBar 会被弹层挡住，所以直接写在按钮上方。
class FormError extends StatelessWidget {
  const FormError(this.text, {super.key});
  final String? text;

  @override
  Widget build(BuildContext context) => text == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Semantics(
            liveRegion: true,
            child: Text(text!, style: TextStyle(fontSize: 13, color: context.colors.red)),
          ),
        );
}

/// 桌面窗口较宽时把内容限制在合适的宽度内居中。
class Narrow extends StatelessWidget {
  const Narrow({super.key, required this.child, this.maxWidth = 640});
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

void showSnack(BuildContext context, String text, {String? action, VoidCallback? onAction}) {
  final wide = MediaQuery.sizeOf(context).width >= 600;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(text),
      width: wide ? 420 : null,
      duration: Duration(seconds: action == null ? 4 : 6),
      persist: false,
      action: action == null ? null : SnackBarAction(label: action, onPressed: onAction!),
    ));
}
