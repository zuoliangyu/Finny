import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/core/entry_parser.dart';
import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 打开记账确认面板。保存或删除后返回预算提醒列表（可能为空），取消返回 null。
Future<List<String>?> showEntrySheet(
  BuildContext context,
  AppState state, {
  ParsedEntry? parsed,
  String? input,
  Txn? existing,
}) {
  return showModalBottomSheet<List<String>>(
    context: context,
    isScrollControlled: true,
    backgroundColor: FinnyColors.card,
    constraints: const BoxConstraints(maxWidth: 560),
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
    builder: (_) => EntrySheet(state: state, parsed: parsed, input: input, existing: existing),
  );
}

class EntrySheet extends StatefulWidget {
  const EntrySheet({super.key, required this.state, this.parsed, this.input, this.existing});
  final AppState state;
  final ParsedEntry? parsed;
  final String? input;
  final Txn? existing;

  @override
  State<EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends State<EntrySheet> {
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late DateTime _time;
  late int _categoryId;
  late ClassSource _source;
  CategorySuggestion? _suggestion;
  bool _classifying = false;
  bool _saving = false;
  String _classifiedNote = '';
  BudgetStatus? _current;
  late Txn? _existing;

  AppState get state => widget.state;
  bool get _editing => _existing != null;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _existing = e;
    final p = widget.parsed;
    _amount = TextEditingController(text: formatYuan(e?.amount ?? p?.amountCents ?? 0, grouping: false));
    _note = TextEditingController(text: e?.note ?? p?.note ?? '');
    _time = e?.time ?? p?.time ?? state.clock();
    _categoryId = e?.categoryId ?? state.categories.firstWhere((c) => c.isFallback).id;
    _source = e?.classSource ?? ClassSource.fallback;
    _classifiedNote = _note.text;
    state.statusFor(state.currentPeriod).then((s) {
      if (mounted) setState(() => _current = s);
    });
    if (!_editing) _classify();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _classify() async {
    final note = _note.text.trim();
    setState(() {
      _classifying = true;
      _classifiedNote = note;
    });
    final s = await state.suggest(note);
    if (!mounted) return;
    setState(() {
      _classifying = false;
      _suggestion = s;
      if (_source != ClassSource.manual && _source != ClassSource.confirmed) {
        _categoryId = s.categoryId;
        _source = s.source;
      }
    });
  }

  void _pick(int id) {
    setState(() {
      _categoryId = id;
      _source = _suggestion != null && _suggestion!.categoryId == id
          ? _suggestion!.source
          : _existing?.origin == EntryOrigin.imported ? ClassSource.confirmed : ClassSource.manual;
    });
  }

  int? get _amountCents => parseYuan(_amount.text);

  void _copy() {
    setState(() {
      _existing = null;
      _time = state.clock();
      _source = ClassSource.manual;
      _suggestion = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final cents = _amountCents;
    if (cents == null || cents <= 0) {
      showSnack(context, '请填写有效金额');
      return;
    }
    setState(() => _saving = true);
    final draft = TxnDraft(
      id: _existing?.id,
      amount: cents,
      note: _note.text.trim(),
      categoryId: _categoryId,
      time: _time,
      origin: _existing?.origin ?? EntryOrigin.manual,
      classSource: _source,
    );
    final alerts = await state.save(draft);
    if (mounted) Navigator.pop(context, alerts);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这笔记录？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除', style: TextStyle(color: FinnyColors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await state.deleteTxn(_existing!.id);
    if (mounted) Navigator.pop(context, const <String>[]);
  }

  Future<void> _pickTime() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _time,
      firstDate: _time.year < 2000 ? _time : DateTime(2000),
      lastDate: _time.year > state.clock().year + 1 ? _time : DateTime(state.clock().year + 1, 12, 31),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_time));
    setState(() {
      _time = DateTime(date.year, date.month, date.day, time?.hour ?? _time.hour, time?.minute ?? _time.minute);
    });
  }

  Future<void> _moreCategories() async {
    final id = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择分类'),
        content: SizedBox(
          width: 360,
          child: Wrap(
            spacing: 6,
            runSpacing: 10,
            children: [
              for (final c in state.categories)
                InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => Navigator.pop(context, c.id),
                  child: SizedBox(
                    width: 76,
                    child: Column(
                      children: [
                        CategoryBadge(name: c.name, icon: c.icon, color: c.color),
                        const SizedBox(height: 4),
                        Text(c.name,
                            style: TextStyle(
                              fontSize: 12,
                              color: c.id == _categoryId ? FinnyColors.green : FinnyColors.ink2,
                              fontWeight: c.id == _categoryId ? FontWeight.w700 : FontWeight.w400,
                            )),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (id != null) _pick(id);
  }

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): _save,
        const SingleActivator(LogicalKeyboardKey.numpadEnter): _save,
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.pop(context),
      },
      child: Focus(
        autofocus: true,
        child: Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 5,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: FinnyColors.line,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
                if (widget.input != null) _echo(),
                if (widget.existing != null)
                  Row(children: [
                    Expanded(
                      child: Text(_editing ? '编辑记录' : '新增记录',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ),
                    if (_editing)
                      TextButton.icon(
                        onPressed: _saving || _classifying ? null : _copy,
                        icon: const Icon(Icons.copy_outlined, size: 16),
                        label: const Text('再记一笔'),
                      )
                    else
                      const Text('原记录保留', style: TextStyle(color: FinnyColors.ink2)),
                  ]),
                _amountField(),
                const SizedBox(height: 4),
                _categoryRow(),
                _chips(),
                const Divider(),
                _noteField(),
                const Divider(),
                _timeRow(),
                const Divider(),
                if (_suggestion != null && !_editing) _why(),
                _impact(),
                const SizedBox(height: 16),
                Row(
                  children: [
                    if (_editing) ...[
                      SizedBox(
                        height: 50,
                        child: OutlinedButton(
                          onPressed: _saving ? null : _delete,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: FinnyColors.red,
                            side: const BorderSide(color: Color(0xFFF0C9C3)),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          child: const Text('删除'),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Expanded(
                      child: SizedBox(
                        height: 50,
                        child: FilledButton(
                          onPressed: _saving ? null : _save,
                          style: FilledButton.styleFrom(
                            backgroundColor: FinnyColors.green,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          child: const Text.rich(
                            TextSpan(text: '保存', children: [
                              TextSpan(
                                text: '  Enter',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w400, color: Color(0xBFFFFFFF)),
                              ),
                            ]),
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _echo() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: FinnyColors.bg, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Expanded(child: Text(widget.input!, style: const TextStyle(fontSize: 15))),
            const Text('Esc 取消', style: TextStyle(fontSize: 12, color: FinnyColors.ink3)),
          ],
        ),
      );

  Widget _amountField() => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            const Text('−¥', style: TextStyle(fontSize: 30, fontWeight: FontWeight.w700)),
            Expanded(
              child: TextField(
                controller: _amount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _save(),
                style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w700).merge(numStyle),
                decoration: const InputDecoration(
                  filled: false,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(horizontal: 2, vertical: 4),
                ),
              ),
            ),
          ],
        ),
      );

  Widget _categoryRow() {
    final c = state.categoryById(_categoryId);
    final showTag = _source.aiChecked || {ClassSource.history, ClassSource.keyword}.contains(_source);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          const Text('分类', style: TextStyle(fontSize: 15, color: FinnyColors.ink2)),
          const Spacer(),
          if (_classifying)
            const Padding(
              padding: EdgeInsets.only(right: 8),
              child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          CategoryBadge(name: c.name, icon: c.icon, color: c.color, size: 24),
          const SizedBox(width: 6),
          Text(c.name, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          if (showTag) SourceTag(_source.label),
        ],
      ),
    );
  }

  Widget _chips() {
    final ids = <int>[
      _categoryId,
      if (_suggestion != null) ...[_suggestion!.categoryId, ..._suggestion!.alternatives],
    ];
    final unique = <int>[];
    for (final id in ids) {
      if (!unique.contains(id) && state.categories.any((c) => c.id == id)) unique.add(id);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final id in unique.take(4)) _chip(state.categoryById(id).name, id == _categoryId, () => _pick(id)),
          _chip('更多…', false, _moreCategories),
        ],
      ),
    );
  }

  Widget _chip(String label, bool on, VoidCallback onTap) => InkWell(
        borderRadius: BorderRadius.circular(99),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: on ? FinnyColors.greenSoft : null,
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: on ? FinnyColors.green : FinnyColors.line),
          ),
          child: Text(label,
              style: TextStyle(
                fontSize: 13,
                color: on ? FinnyColors.green : FinnyColors.ink2,
                fontWeight: on ? FontWeight.w600 : FontWeight.w400,
              )),
        ),
      );

  Widget _noteField() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            const Text('备注', style: TextStyle(fontSize: 15, color: FinnyColors.ink2)),
            const SizedBox(width: 16),
            Expanded(
              child: TextField(
                controller: _note,
                textAlign: TextAlign.right,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _save(),
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                decoration: const InputDecoration(
                  hintText: '描述',
                  filled: false,
                  border: InputBorder.none,
                ),
              ),
            ),
            if (_note.text.trim() != _classifiedNote && _note.text.trim().isNotEmpty)
              TextButton(
                onPressed: () {
                  _source = ClassSource.fallback;
                  _classify();
                },
                child: const Text('重新分类'),
              ),
          ],
        ),
      );

  Widget _timeRow() {
    final today = dateOnly(state.clock());
    final diff = daysBetween(dateOnly(_time), today);
    final day = switch (diff) {
      0 => '今天',
      1 => '昨天',
      2 => '前天',
      _ => '${_time.year == today.year ? '' : '${_time.year}年'}${_time.month}月${_time.day}日',
    };
    final hm = '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';
    return InkWell(
      onTap: _pickTime,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 13),
        child: Row(
          children: [
            const Text('时间', style: TextStyle(fontSize: 15, color: FinnyColors.ink2)),
            const Spacer(),
            Text('$day $hm ›', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  Widget _why() {
    final s = _suggestion!;
    final c = state.categoryById(s.categoryId);
    String text;
    switch (s.source) {
      case ClassSource.history:
        text = '你以前把「${s.matched}」记成「${c.name}」，这次直接沿用。';
      case ClassSource.keyword:
        text = '描述里有关键词「${s.matched}」，归到「${c.name}」。保存后会按历史记住。';
      case ClassSource.ai:
        text = '本地没匹配上，所以调用了 AI。保存后会记住，下次同样的描述不再调用 AI。';
      default:
        text = state.settings.aiConfigured
            ? '没有匹配到分类，先归到「${c.name}」，可以点上面改。'
            : '本地没匹配到分类，先归到「${c.name}」。在设置里配置 AI 后，这种情况会交给 AI 判断。';
    }
    if (s.aiError != null) text += '\nAI 调用失败：${s.aiError}';
    final steps = <Widget>[];
    for (final skipped in s.skipped) {
      steps.add(_step(skipped == ClassSource.history ? '历史记录' : skipped.label, crossed: true));
      steps.add(const Text(' → ', style: TextStyle(color: FinnyColors.violet)));
    }
    steps.add(_step(
      s.source == ClassSource.fallback ? '默认「${c.name}」' : '${s.source == ClassSource.history ? '历史记录' : s.source.label}：${c.name}',
    ));
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: FinnyColors.violetSoft, borderRadius: BorderRadius.circular(14)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, runSpacing: 4, children: steps),
          const SizedBox(height: 6),
          Text(text, style: const TextStyle(fontSize: 12.5, color: Color(0xFF4B3FA6), height: 1.6)),
        ],
      ),
    );
  }

  Widget _step(String label, {bool crossed = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: crossed ? FinnyColors.ink3 : const Color(0xFF4B3FA6),
            fontWeight: crossed ? FontWeight.w400 : FontWeight.w600,
            decoration: crossed ? TextDecoration.lineThrough : null,
          ),
        ),
      );

  /// 保存后本月剩余和今日情况。
  Widget _impact() {
    final s = _current;
    final cents = _amountCents ?? 0;
    if (s == null || !s.hasBudget || !s.period.contains(_time)) return const SizedBox.shrink();
    final old = _existing;
    final oldInPeriod = old != null && s.period.contains(old.time) ? old.amount : 0;
    final remaining = s.remaining! - cents + oldInPeriod;
    final today = dateOnly(state.clock());
    final isToday = dateOnly(_time) == today;
    final oldToday = old != null && dateOnly(old.time) == today ? old.amount : 0;
    final todayLeft = isToday && s.todayAllowance != null ? s.todayAllowance! - cents + oldToday : null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(child: _impactBox('保存后本月${remaining < 0 ? '超支' : '剩余'}', remaining)),
          if (todayLeft != null) ...[
            const SizedBox(width: 10),
            Expanded(child: _impactBox(todayLeft < 0 ? '今日超支' : '今日还可花', todayLeft)),
          ],
        ],
      ),
    );
  }

  Widget _impactBox(String label, int value) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(color: FinnyColors.bg, borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(fontSize: 12, color: FinnyColors.ink2)),
            const SizedBox(height: 2),
            Text(
              '¥${formatYuan(value.abs())}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: value < 0 ? FinnyColors.red : FinnyColors.ink,
              ).merge(numStyle),
            ),
          ],
        ),
      );
}
