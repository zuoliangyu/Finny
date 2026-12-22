import 'package:material_ui/material_ui.dart';

import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 分类和分类记忆。
class CategoryManagePage extends StatelessWidget {
  const CategoryManagePage({super.key, required this.state});
  final AppState state;

  static const _learnedLimit = 50;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, _) => Scaffold(
          appBar: AppBar(title: const Text('分类'), actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: FilledButton(onPressed: () => _edit(context, null), child: const Text('新建分类')),
            ),
          ]),
          body: PageList(children: [
            RowGroup(children: [
              for (final c in state.categories)
                ListTile(
                  leading: CategoryBadge(name: c.name, icon: c.icon, color: c.color),
                  title: Text(c.name),
                  subtitle: Text(
                    c.isFallback ? '没有匹配到分类时使用' : c.keywords.isEmpty ? '没有关键词' : c.keywords.join('、'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _edit(context, c),
                ),
            ]),
            SectionTitle('学到的分类 ${state.learned.length}'),
            if (state.learned.isEmpty)
              Text('保存记录后会记住「描述 → 分类」，下次直接沿用。', style: context.caption)
            else
              RowGroup(children: [
                for (final m in state.learned.take(_learnedLimit)) _learned(context, m),
              ]),
            if (state.learned.length > _learnedLimit)
              Text('只显示最近 $_learnedLimit 条', style: context.caption),
          ]),
        ),
      );

  Widget _learned(BuildContext context, LearnedMapping m) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
        child: Row(children: [
          Expanded(
            child: Text(m.key, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14)),
          ),
          const SizedBox(width: 12),
          Text('${state.categoryById(m.categoryId).name} · ${m.hits} 次', style: context.caption),
          IconButton(
            tooltip: '忘掉',
            icon: const Icon(Icons.close, size: 16),
            onPressed: () async {
              await state.forget(m.key);
              if (!context.mounted) return;
              showSnack(context, '已忘掉「${m.key}」', action: '撤销', onAction: () => state.restoreLearned(m));
            },
          ),
        ]),
      );

  Future<void> _edit(BuildContext context, Category? c) => showDialog<void>(
        context: context,
        builder: (_) => _CategoryDialog(state: state, category: c),
      );
}

const categoryPalette = <int>[
  0xFFC46A24, 0xFF3B6AA8, 0xFFB8455C, 0xFF2F7D5B, 0xFF6A5ACD, 0xFF8A6A3C,
  0xFF4F7C8A, 0xFF2D8790, 0xFFB07D12, 0xFF5B6B80, 0xFFA8637D, 0xFF7D847F,
];

class _CategoryDialog extends StatefulWidget {
  const _CategoryDialog({required this.state, this.category});
  final AppState state;
  final Category? category;

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final TextEditingController _name;
  late final TextEditingController _icon;
  late final TextEditingController _keywords;
  late int _color;
  late final Object _initial;
  String? _error;

  Object get _snapshot => (_name.text, _icon.text, _keywords.text, _color);

  @override
  void initState() {
    super.initState();
    final c = widget.category;
    _name = TextEditingController(text: c?.name ?? '');
    final automatic = c == null || categorySymbols[c.name]?.letter == c.icon;
    _icon = TextEditingController(text: automatic ? '' : c.icon);
    _keywords = TextEditingController(text: c?.keywords.join('、') ?? '');
    _color = c?.color ?? categoryPalette.first;
    _initial = _snapshot;
  }

  @override
  void dispose() {
    _name.dispose();
    _icon.dispose();
    _keywords.dispose();
    super.dispose();
  }

  void _changed(String _) => setState(() => _error = null);

  String get _iconValue {
    final custom = _icon.text.trim();
    if (custom.isNotEmpty) return custom.characters.first;
    final name = _name.text.trim();
    return categorySymbols[name]?.letter ?? (name.isEmpty ? '' : name.characters.first);
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '请填写名称');
      return;
    }
    if (widget.state.categories.any((c) => c.name == name && c.id != widget.category?.id)) {
      setState(() => _error = '已有同名分类');
      return;
    }
    try {
      await widget.state.saveCategory(
        id: widget.category?.id,
        name: name,
        icon: _iconValue,
        color: _color,
        keywords: Category.splitKeywords(_keywords.text),
      );
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _error = '保存失败，请稍后重试');
    }
  }

  Future<void> _delete() async {
    final c = widget.category!;
    final count = await widget.state.repo.countTxnsInCategory(c.id);
    if (!mounted) return;
    final ok = await confirmDialog(context,
        title: '删除「${c.name}」？',
        content: count == 0 ? '这个分类下没有记录。' : '这个分类下的 $count 条记录会移到「其他」。',
        action: '删除',
        danger: true);
    if (!ok) return;
    await widget.state.deleteCategory(c.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.category;
    return DirtyGuard(
      dirty: _snapshot != _initial,
      child: AlertDialog(
        title: Text(c == null ? '新建分类' : '编辑分类'),
        scrollable: true,
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 6),
              Row(children: [
                CategoryBadge(name: _name.text.trim(), icon: _iconValue, color: _color, size: 40),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _name,
                    decoration: const InputDecoration(labelText: '名称'),
                    onChanged: _changed,
                  ),
                ),
                const SizedBox(width: 10),
                SizedBox(
                  width: 76,
                  child: TextField(
                    controller: _icon,
                    maxLength: 1,
                    decoration: const InputDecoration(labelText: '图标', hintText: '自动', counterText: ''),
                    onChanged: _changed,
                  ),
                ),
              ]),
              const SizedBox(height: 6),
              Text('图标可填一个 emoji 或单字，留空自动匹配', style: context.caption),
              const SizedBox(height: 12),
              ColorSwatches(
                colors: categoryPalette,
                value: _color,
                onChanged: (v) => setState(() => _color = v),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _keywords,
                minLines: 2,
                maxLines: 4,
                onChanged: _changed,
                decoration: const InputDecoration(
                  labelText: '关键词',
                  helperText: '用顿号、逗号或空格分隔',
                  alignLabelWithHint: true,
                ),
              ),
              FormError(_error),
            ],
          ),
        ),
        actions: [
          if (c != null && !c.isFallback)
            TextButton(
              onPressed: _delete,
              style: TextButton.styleFrom(foregroundColor: context.colors.red),
              child: const Text('删除'),
            ),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          FilledButton(onPressed: _save, child: const Text('保存')),
        ],
      ),
    );
  }
}
