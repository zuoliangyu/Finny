import 'package:material_ui/material_ui.dart';

import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 宽屏用居中对话框，窄屏用底部面板。
Future<T?> showPanel<T>(BuildContext context, WidgetBuilder builder) {
  if (isWide(context)) {
    return showDialog<T>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        // 对话框不贴底边，不需要再给平板的手势条留空。
        child: MediaQuery.removePadding(
          context: context,
          removeBottom: true,
          child: SizedBox(width: 480, child: Builder(builder: builder)),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    // 下拉关闭会绕过未保存提示。
    enableDrag: false,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: builder,
  );
}

/// 标题和底部按钮固定，只滚动中间内容。
class PanelFrame extends StatelessWidget {
  const PanelFrame({
    super.key,
    required this.title,
    required this.children,
    required this.actions,
    this.trailing,
    this.error,
    this.dirty = false,
    this.dirtyTitle = '放弃修改？',
  });

  final String title;
  final List<Widget> children;
  final List<Widget> actions;
  final Widget? trailing;
  final String? error;
  final bool dirty;
  final String dirtyTitle;

  @override
  Widget build(BuildContext context) => DirtyGuard(
        dirty: dirty,
        title: dirtyTitle,
        child: Padding(
          padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom + MediaQuery.paddingOf(context).bottom),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 10, 6),
                child: Row(children: [
                  Expanded(
                    child: Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                  ?trailing,
                  const CloseButton(),
                ]),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  FormError(error),
                  const SizedBox(height: 12),
                  Row(children: actions),
                ]),
              ),
            ],
          ),
        ),
      );
}

/// 有未保存的修改时，点空白处或按返回键先确认。
class DirtyGuard extends StatelessWidget {
  const DirtyGuard({super.key, required this.dirty, this.title = '放弃修改？', required this.child});
  final bool dirty;
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
        canPop: !dirty,
        onPopInvokedWithResult: (didPop, _) async {
          // 同一页面的其他拦截也会触发这里。
          if (didPop || !dirty) return;
          final leave = await confirmDialog(context, title: title, action: '放弃', danger: true);
          if (leave && context.mounted) Navigator.pop(context);
        },
        child: child,
      );
}

Future<bool> confirmDialog(
  BuildContext context, {
  required String title,
  String? content,
  required String action,
  bool danger = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(title),
      content: content == null ? null : Text(content),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: danger
              ? FilledButton.styleFrom(
                  backgroundColor: context.colors.red, foregroundColor: context.colors.surface)
              : null,
          child: Text(action),
        ),
      ],
    ),
  );
  return result == true;
}

/// 无边框输入，用于大号金额和行内编辑。
const plainInput = InputDecoration(
  border: InputBorder.none,
  enabledBorder: InputBorder.none,
  focusedBorder: InputBorder.none,
  disabledBorder: InputBorder.none,
  contentPadding: EdgeInsets.symmetric(vertical: 8),
);
