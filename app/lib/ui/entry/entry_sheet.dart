import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/core/entry_parser.dart';
import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

typedef EntryResult = ({List<String> alerts, DateTime? savedAt, Map<String, Object?>? deleted});

/// 打开记账面板并给出结果提示。保存或删除后返回 true，取消返回 false。
/// [inPeriod] 表示当前页面只显示所选周期，记到别处时提示去向。
Future<bool> openEntry(
  BuildContext context,
  AppState state, {
  ParsedEntry? parsed,
  Txn? existing,
  bool inPeriod = false,
}) async {
  final result = await showPanel<EntryResult>(
      context, (_) => EntrySheet(state: state, parsed: parsed, existing: existing));
  if (result == null) return false;
  if (!context.mounted) return true;
  if (result.deleted case final row?) {
    final note = row['note'] as String? ?? '';
    showSnack(context, '已删除${note.isEmpty ? '' : '「$note」'} ${formatMoney(row['amount'] as int)}',
        action: '撤销', onAction: () => state.restoreTxn(row));
    return true;
  }
  final time = result.savedAt!;
  final elsewhere = inPeriod && !state.selectedPeriod.contains(time);
  final messages = [
    if (elsewhere) '已记到 ${time.year == state.clock().year ? '' : '${time.year}年'}${time.month}月${time.day}日',
    ...result.alerts,
  ];
  if (messages.isEmpty) return true;
  showSnack(context, messages.join('；'),
      action: elsewhere ? '查看' : null,
      onAction: elsewhere ? () => state.selectPeriod(Period.containing(time, state.settings.startDay)) : null);
  return true;
}

class EntrySheet extends StatefulWidget {
  const EntrySheet({super.key, required this.state, this.parsed, this.existing});
  final AppState state;
  final ParsedEntry? parsed;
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

  /// 分类进行中时非空，得到结果或用户自己选了分类后完成。
  Completer<void>? _classifying;
  int _token = 0;
  bool _saving = false;

  /// 点保存后分类仍没返回，此时可以不等结果直接保存。
  bool _slow = false;
  String _classifiedNote = '';
  String? _error;
  BudgetStatus? _current;
  late Txn? _existing;

  /// 新账单打开时的内容。自动分类的结果不算用户改动，手动选过分类才算。
  late ({int? amount, String note, DateTime time}) _initial;
  bool _picked = false;

  AppState get state => widget.state;
  bool get _editing => _existing != null;

  /// 从空白面板开始记，先填金额。
  bool get _blank => widget.existing == null && widget.parsed == null;
  int? get _amountCents => parseYuan(_amount.text);

  bool get _dirty {
    final e = _existing;
    if (e == null) {
      return _picked || (amount: _amountCents, note: _note.text.trim(), time: _time) != _initial;
    }
    return _amountCents != e.amount || _note.text.trim() != e.note || _categoryId != e.categoryId || _time != e.time;
  }

  void _snapshot() {
    _initial = (amount: _amountCents, note: _note.text.trim(), time: _time);
    _picked = false;
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    final p = widget.parsed;
    _existing = e;
    _amount = TextEditingController(
        text: _blank ? '' : formatYuan(e?.amount ?? p?.amountCents ?? 0, grouping: false));
    _note = TextEditingController(text: e?.note ?? p?.note ?? '');
    _time = e?.time ?? p?.time ?? state.clock();
    _categoryId = e?.categoryId ?? state.categories.firstWhere((c) => c.isFallback).id;
    _source = e?.classSource ?? ClassSource.fallback;
    _classifiedNote = _note.text.trim();
    _snapshot();
    // 首页已有今天算好的本期状态时直接用，打开面板不用等查询。
    final cached = state.freshStatus;
    if (cached != null) {
      _current = cached;
    } else {
      state.statusFor(state.currentPeriod).then((s) {
        if (mounted) setState(() => _current = s);
      });
    }
    if (!_editing) _classify();
  }

  @override
  void dispose() {
    _finishClassifying();
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _finishClassifying() {
    _classifying?.complete();
    _classifying = null;
  }

  Future<void> _classify() async {
    final token = ++_token;
    final note = _note.text.trim();
    _source = ClassSource.fallback;
    _classifiedNote = note;
    _classifying ??= Completer<void>();
    CategorySuggestion? result;
    try {
      result = await state.suggest(note);
    } catch (_) {
      // 分类失败不影响记账，沿用当前分类。
    }
    // 只采用最后一次请求，且不覆盖用户自己选的分类。
    if (!mounted || token != _token) return;
    setState(() {
      _suggestion = result;
      if (result != null && _source == ClassSource.fallback) {
        _categoryId = result.categoryId;
        _source = result.source;
      }
      _finishClassifying();
    });
  }

  void _pick(int id) => setState(() {
        _categoryId = id;
        _picked = true;
        _source = _suggestion?.categoryId == id
            ? _suggestion!.source
            : _existing?.origin == EntryOrigin.imported ? ClassSource.confirmed : ClassSource.manual;
        _finishClassifying();
      });

  void _copy() => setState(() {
        _existing = null;
        _time = state.clock();
        _source = ClassSource.manual;
        _suggestion = null;
        _snapshot();
      });

  Future<void> _save() async {
    if (_saving) return;
    final cents = _amountCents;
    if (cents == null || cents <= 0) {
      setState(() => _error = '请填写有效金额，最多两位小数');
      return;
    }
    // 从空白面板写的备注还没分类过。
    if (_blank && !_picked && _note.text.trim() != _classifiedNote) _classify();
    setState(() {
      _saving = true;
      _slow = false;
      _error = null;
    });
    // 连按两次回车时等分类返回，避免误记到「其他」。网络慢时让用户决定要不要继续等。
    if (_classifying case final waiting?) {
      final timer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _slow = true);
      });
      await waiting.future;
      timer.cancel();
      if (!mounted) return;
      // 等待期间打开了「放弃这笔？」等弹窗，不能替用户保存，否则还会误关弹窗。
      if (ModalRoute.of(context)?.isCurrent == false) {
        setState(() => _saving = false);
        return;
      }
    }
    final draft = TxnDraft(
      id: _existing?.id,
      amount: cents,
      note: _note.text.trim(),
      categoryId: _categoryId,
      time: _time,
      origin: _existing?.origin ?? EntryOrigin.manual,
      classSource: _source,
    );
    try {
      final alerts = await state.save(draft);
      if (mounted) Navigator.pop(context, (alerts: alerts, savedAt: _time, deleted: null));
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败，请检查可用空间后重试';
        });
      }
    }
  }

  Future<void> _delete() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final row = await state.deleteTxn(_existing!.id);
      if (!mounted) return;
      Navigator.pop(context, row == null ? null : (alerts: const <String>[], savedAt: null, deleted: row));
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '删除失败，请稍后重试';
        });
      }
    }
  }

  Future<void> _pickTime() async {
    final today = dateOnly(state.clock());
    final date = await showDatePicker(
      context: context,
      initialDate: _time,
      firstDate: _time.year < 2000 ? _time : DateTime(2000),
      // 首页不显示未来月份，新账单只能记到今天。
      lastDate: _time.isAfter(today) ? _time : today,
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_time));
    if (!mounted) return;
    setState(() {
      _time = DateTime(date.year, date.month, date.day, time?.hour ?? _time.hour, time?.minute ?? _time.minute);
    });
  }

  Future<void> _moreCategories() async {
    final id = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择分类'),
        scrollable: true,
        content: SizedBox(
          width: 360,
          child: Wrap(spacing: 4, runSpacing: 4, children: [
            for (final c in state.categories)
              InkWell(
                borderRadius: BorderRadius.circular(radiusControl),
                onTap: () => Navigator.pop(context, c.id),
                child: Container(
                  width: 76,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(
                    color: c.id == _categoryId ? context.colors.muted : null,
                    borderRadius: BorderRadius.circular(radiusControl),
                  ),
                  child: Column(children: [
                    CategoryBadge(name: c.name, icon: c.icon, color: c.color),
                    const SizedBox(height: 6),
                    Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: context.colors.ink)),
                  ]),
                ),
              ),
          ]),
        ),
      ),
    );
    if (id != null && mounted) _pick(id);
  }

  @override
  Widget build(BuildContext context) {
    final waiting = _saving && _classifying != null;
    return PanelFrame(
        title: _editing ? '编辑记录' : widget.existing != null ? '新增记录' : '记一笔',
        // 等分类时关掉面板，这笔就没有记上，同样要先确认。
        dirty: waiting || _dirty && !_saving,
        dirtyTitle: waiting ? '还没有保存，放弃这笔？' : _editing ? '放弃修改？' : '放弃这笔？',
        error: _error,
        trailing: _editing
            ? TextButton(onPressed: _saving ? null : _copy, child: const Text('再记一笔'))
            : null,
        actions: [
          if (_editing) ...[
            OutlinedButton(
              onPressed: _saving ? null : _delete,
              style: OutlinedButton.styleFrom(foregroundColor: context.colors.red),
              child: const Text('删除'),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: waiting && _slow
                ? FilledButton(
                    onPressed: () => setState(_finishClassifying),
                    child: Text('不等了，记到「${state.categoryById(_categoryId).name}」',
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                  )
                : FilledButton(
                    // 打开后直接按回车即可保存，焦点在其他按钮上时回车只触发那个按钮。
                    autofocus: !_blank,
                    onPressed: _save,
                    child: Text(!_saving ? '保存' : waiting ? '正在分类…' : '保存中…'),
                  ),
          ),
        ],
        children: [
          _amountField(),
          _alternatives(),
          const SizedBox(height: 8),
          _categories(),
          const SizedBox(height: 12),
          const Divider(),
          _noteField(),
          const Divider(),
          _timeRow(),
          const Divider(),
          _impact(),
        ],
      );
  }

  Widget _amountField() {
    final style = const TextStyle(fontSize: 32, fontWeight: FontWeight.w600).merge(numStyle);
    return Row(children: [
      Text('¥', style: style.copyWith(color: context.colors.ink3)),
      const SizedBox(width: 6),
      Expanded(
        child: TextField(
          controller: _amount,
          autofocus: _blank,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: moneyInputFormatters,
          onChanged: (_) => setState(() => _error = null),
          onSubmitted: (_) => _save(),
          style: style,
          decoration: plainInput,
        ),
      ),
    ]);
  }

  /// 一句话里有多个数字时，让用户一键改选，不必手动重填。
  Widget _alternatives() {
    final parsed = widget.parsed;
    if (parsed == null || parsed.alternatives.isEmpty) return const SizedBox.shrink();
    final options = [(cents: parsed.amountCents!, note: parsed.note), ...parsed.alternatives];
    return Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text('金额是', style: context.caption),
      for (final option in options)
        _chip(formatMoney(option.cents), option.cents == _amountCents, () {
          setState(() {
            _amount.text = formatYuan(option.cents, grouping: false);
            _note.text = option.note;
          });
          if (option.note != _classifiedNote) _classify();
        }),
    ]);
  }

  Widget _categories() {
    final s = _suggestion;
    final ids = {_categoryId, if (s != null) ...[s.categoryId, ...s.alternatives]}
        .where((id) => state.categories.any((c) => c.id == id));
    final reason = _classifying != null
        ? '正在分类…'
        : s == null || _source != s.source
            ? null
            : switch (s.source) {
                ClassSource.history => '沿用上次「${s.matched}」的分类',
                ClassSource.keyword => '匹配关键词「${s.matched}」',
                ClassSource.ai => '由 AI 判断，保存后会记住',
                _ => s.aiError == null ? '没有匹配到分类，可以手动选择' : 'AI 分类失败：${s.aiError}',
              };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final id in ids.take(4)) _chip(state.categoryById(id).name, id == _categoryId, () => _pick(id)),
        _chip('更多…', false, _moreCategories),
      ]),
      if (reason != null)
        Padding(padding: const EdgeInsets.only(top: 6), child: Text(reason, style: context.caption)),
    ]);
  }

  Widget _chip(String label, bool on, VoidCallback onTap) {
    final c = context.colors;
    return Semantics(
      button: true,
      selected: on,
      child: InkWell(
        borderRadius: BorderRadius.circular(radiusControl),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: on ? c.accentSoft : null,
            borderRadius: BorderRadius.circular(radiusControl),
            border: Border.all(color: on ? c.accent : c.line),
          ),
          child: Text(label,
              style: TextStyle(fontSize: 13, color: on ? c.accent : c.ink2, fontWeight: on ? FontWeight.w600 : null)),
        ),
      ),
    );
  }

  Widget _noteField() => Row(children: [
        Text('备注', style: TextStyle(fontSize: 14, color: context.colors.ink3)),
        const SizedBox(width: 16),
        Expanded(
          child: TextField(
            controller: _note,
            textAlign: TextAlign.right,
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => _save(),
            style: const TextStyle(fontSize: 14),
            decoration: plainInput.copyWith(
                hintText: '添加备注', contentPadding: const EdgeInsets.symmetric(vertical: 14)),
          ),
        ),
        if (_note.text.trim() != _classifiedNote && _note.text.trim().isNotEmpty)
          TextButton(onPressed: () => setState(_classify), child: const Text('重新分类')),
      ]);

  Widget _timeRow() {
    final today = dateOnly(state.clock());
    final day = switch (daysBetween(dateOnly(_time), today)) {
      0 => '今天',
      1 => '昨天',
      2 => '前天',
      _ => '${_time.year == today.year ? '' : '${_time.year}年'}${_time.month}月${_time.day}日',
    };
    final hm = '${_time.hour.toString().padLeft(2, '0')}:${_time.minute.toString().padLeft(2, '0')}';
    return InkWell(
      onTap: _pickTime,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14),
        child: Row(children: [
          Text('时间', style: TextStyle(fontSize: 14, color: context.colors.ink3)),
          const SizedBox(width: 16),
          Expanded(
            child: Text('$day $hm', textAlign: TextAlign.right, style: const TextStyle(fontSize: 14).merge(numStyle)),
          ),
        ]),
      ),
    );
  }

  /// 保存后本月剩余和今日情况。
  Widget _impact() {
    final s = _current;
    if (s == null || !s.hasBudget || !s.period.contains(_time)) return const SizedBox.shrink();
    final cents = _amountCents ?? 0;
    final old = _existing;
    final oldInPeriod = old != null && s.period.contains(old.time) ? old.amount : 0;
    final remaining = s.remaining! - cents + oldInPeriod;
    final today = dateOnly(state.clock());
    final oldToday = old != null && dateOnly(old.time) == today ? old.amount : 0;
    final left = dateOnly(_time) == today && s.todayAllowance != null ? s.todayAllowance! - cents + oldToday : null;
    TextStyle style(int value) =>
        context.caption.merge(numStyle).copyWith(color: value < 0 ? context.colors.red : null);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(spacing: 16, runSpacing: 2, children: [
        Text('保存后本月${remaining < 0 ? '超支' : '剩余'} ${formatMoney(remaining.abs())}', style: style(remaining)),
        if (left != null)
          Text('${left < 0 ? '今日超支' : '今日还可花'} ${formatMoney(left.abs())}', style: style(left)),
      ]),
    );
  }
}
