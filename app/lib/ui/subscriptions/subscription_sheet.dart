import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 打开订阅面板。保存时顺带入账的，关闭后给出提示。
Future<void> openSubscription(BuildContext context, AppState state, [Subscription? sub]) async {
  final message = await showPanel<String>(context, (_) => SubscriptionSheet(state: state, existing: sub));
  if (message != null && context.mounted) showSnack(context, message);
}

const _presets = <(CycleUnit, int), String>{
  (CycleUnit.week, 1): '每周',
  (CycleUnit.month, 1): '每月',
  (CycleUnit.month, 3): '每季度',
  (CycleUnit.month, 6): '每半年',
  (CycleUnit.year, 1): '每年',
};

class SubscriptionSheet extends StatefulWidget {
  const SubscriptionSheet({super.key, required this.state, this.existing});
  final AppState state;
  final Subscription? existing;

  @override
  State<SubscriptionSheet> createState() => _SubscriptionSheetState();
}

class _SubscriptionSheetState extends State<SubscriptionSheet> {
  late final TextEditingController _name, _amount, _note, _interval;
  late String _icon, _currency;
  late int _color, _categoryId;
  late CycleUnit _unit;
  late DateTime _startDate;
  late bool _autoRecord, _custom;
  late SubStatus _status;
  late final Object _initial;
  List<Txn> _charges = const [];
  bool _saving = false, _more = false, _history = false;
  String? _error;

  AppState get state => widget.state;
  int? get _every => switch (int.tryParse(_interval.text)) { final n? when n > 0 && n <= 9999 => n, _ => null };

  Object get _snapshot => (
        _name.text, _amount.text, _note.text, _interval.text, _icon, _currency,
        _color, _categoryId, _unit, _startDate, _autoRecord, _status,
      );

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name);
    _amount = TextEditingController(text: e == null ? '' : formatYuan(e.amountCents, grouping: false));
    _note = TextEditingController(text: e?.note);
    _interval = TextEditingController(text: '${e?.cycleEvery ?? 1}');
    _icon = e?.icon ?? '📦';
    _color = e?.color ?? _palette.first;
    _currency = e?.currency ?? 'CNY';
    _unit = e?.cycleUnit ?? CycleUnit.month;
    _custom = !_presets.containsKey((_unit, e?.cycleEvery ?? 1));
    _categoryId = e?.categoryId ?? state.categories.firstWhere((c) => c.isFallback).id;
    _startDate = e?.startDate ?? dateOnly(state.clock());
    _autoRecord = e?.autoRecord ?? true;
    _status = e?.status ?? SubStatus.active;
    _more = _note.text.isNotEmpty;
    _initial = _snapshot;
    for (final field in [_name, _amount, _note, _interval]) {
      field.addListener(_changed);
    }
    if (e != null) {
      state.subscriptionCharges(e.id).then((rows) {
        if (mounted) setState(() => _charges = rows);
      });
    }
  }

  @override
  void dispose() {
    for (final field in [_name, _amount, _note, _interval]) {
      field.dispose();
    }
    super.dispose();
  }

  void _changed() => setState(() => _error = null);

  /// 与保存时使用同一套规则推算。
  DateTime? get _nextDue {
    final every = _every;
    final old = widget.existing;
    if (every == null) return null;
    return old == null
        ? nextDueAfter(_startDate, _unit, every, state.clock())
        : dueAfterEdit(old, start: _startDate, unit: _unit, every: every, status: _status, now: state.clock());
  }

  /// 保存后会立刻自动记一笔，需要在按钮上说明。
  bool get _willRecord {
    final due = _nextDue;
    if (due == null || _status != SubStatus.active || _currency != 'CNY' || !_autoRecord) return false;
    final today = dateOnly(state.clock());
    final following = nextDueAfter(_startDate, _unit, _every!, DateTime(due.year, due.month, due.day + 1));
    return !due.isAfter(today) && following.isAfter(today);
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    final cents = parseYuan(_amount.text) ?? 0;
    final every = _every;
    final problem = name.isEmpty
        ? '请填写名称'
        : cents <= 0
            ? '请填写有效金额'
            : every == null ? '周期请填写 1 至 9999 的整数' : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final message = _willRecord ? '已记入「$name」${formatMoney(cents)}' : null;
    setState(() => _saving = true);
    try {
      await state.saveSubscription(SubscriptionDraft(
        id: widget.existing?.id,
        name: name,
        icon: _icon,
        color: _color,
        amountCents: cents,
        currency: _currency,
        cycleUnit: _unit,
        cycleEvery: every!,
        startDate: _startDate,
        nextDue: _nextDue!,
        categoryId: _categoryId,
        note: _note.text.trim(),
        status: _status,
        autoRecord: _currency == 'CNY' && _autoRecord,
      ));
      if (mounted) Navigator.pop(context, message);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败，请核对订阅信息';
      });
    }
  }

  Future<void> _delete() async {
    final ok = await confirmDialog(context,
        title: '删除「${widget.existing!.name}」？',
        content: '已入账的扣款会保留。如果只是不再续费，选「停用」可以留下扣款记录。',
        action: '删除',
        danger: true);
    if (!ok || !mounted) return;
    try {
      await state.deleteSubscription(widget.existing!.id);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) setState(() => _error = '删除失败，请稍后重试');
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: _startDate.year < 2010 ? _startDate : DateTime(2010),
      lastDate: DateTime(state.clock().year + 5, 12, 31),
    );
    if (picked != null && mounted) setState(() => _startDate = picked);
  }

  Future<void> _pickIcon() async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择图标'),
        scrollable: true,
        content: SizedBox(
          width: 320,
          child: Wrap(spacing: 4, runSpacing: 4, children: [
            for (final icon in _icons)
              InkWell(
                borderRadius: BorderRadius.circular(radiusControl),
                onTap: () => Navigator.pop(context, icon),
                child: SizedBox.square(
                  dimension: 44,
                  child: Center(child: Text(icon, style: const TextStyle(fontSize: 22))),
                ),
              ),
          ]),
        ),
      ),
    );
    if (result != null && mounted) setState(() => _icon = result);
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.existing;
    final cents = parseYuan(_amount.text) ?? 0;
    return PanelFrame(
      title: existing == null ? '添加订阅' : '编辑订阅',
      dirty: !_saving && _snapshot != _initial,
      error: _error,
      actions: [
        if (existing != null) ...[
          OutlinedButton(
            onPressed: _saving ? null : _delete,
            style: OutlinedButton.styleFrom(foregroundColor: context.colors.red),
            child: const Text('删除'),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_willRecord && cents > 0 ? '保存并入账 ${formatMoney(cents)}' : '保存'),
          ),
        ),
      ],
      children: [
        Row(children: [
          Tooltip(
            message: '选择图标',
            child: InkWell(
              borderRadius: BorderRadius.circular(radiusCard),
              onTap: _pickIcon,
              child: CategoryBadge(name: '', icon: _icon.characters.first, color: _color, size: 46),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(controller: _name, autofocus: existing == null,
                decoration: const InputDecoration(labelText: '名称')),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: const InputDecoration(labelText: '金额'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _dropdown<String>('货币', _currency, {
              for (final code in {'CNY', 'USD', 'EUR', 'GBP', 'JPY', _currency}) code: code,
            }, (v) => _currency = v),
          ),
        ]),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: _dropdown<Object>('周期', _custom ? '' : (_unit, _every ?? 1), {
              ..._presets,
              '': '自定义',
            }, (v) {
              _custom = v is! (CycleUnit, int);
              if (v case (final CycleUnit unit, final int every)) {
                _unit = unit;
                _interval.text = '$every';
              }
            }),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(radiusControl),
              onTap: _pickDate,
              child: InputDecorator(
                decoration: const InputDecoration(labelText: '首次扣款日'),
                // 大字号下缩小显示，日期不能被截断。
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text('${_startDate.year}/${_startDate.month}/${_startDate.day}',
                      strutStyle: const StrutStyle(fontSize: 16, height: 1.5, forceStrutHeight: true),
                      style: const TextStyle(fontSize: 14).merge(numStyle)),
                ),
              ),
            ),
          ),
        ]),
        if (_custom) ...[
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: TextField(
                controller: _interval,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(labelText: '每隔'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _dropdown<CycleUnit>('单位', _unit, {for (final u in CycleUnit.values) u: u.label}, (v) => _unit = v),
            ),
          ]),
        ],
        if (_nextDue case final due? when _status == SubStatus.active)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('下次扣款 ${due.year}年${due.month}月${due.day}日', style: context.caption),
          ),
        const SizedBox(height: 16),
        _dropdown<int>('支出分类', _categoryId, {for (final c in state.categories) c.id: c.name}, (v) => _categoryId = v),
        const SizedBox(height: 8),
        if (_currency != 'CNY')
          Text('外币订阅到期后，请确认实付人民币金额再入账。', style: context.caption)
        else
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('到期自动记账'),
            subtitle: const Text('打开应用时入账，多期积压时逐笔确认'),
            value: _autoRecord,
            onChanged: (v) => setState(() => _autoRecord = v),
          ),
        if (existing != null) ...[
          const SizedBox(height: 8),
          SegmentedButton<SubStatus>(
            segments: const [
              ButtonSegment(value: SubStatus.active, label: Text('订阅中')),
              ButtonSegment(value: SubStatus.paused, label: Text('暂停')),
              ButtonSegment(value: SubStatus.cancelled, label: Text('停用')),
            ],
            selected: {_status},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => _status = v.single),
          ),
        ],
        const SizedBox(height: 8),
        if (_charges.isNotEmpty) ...[
          _fold('已付 ${_charges.length} 笔 · ${formatMoney(_charges.fold(0, (sum, t) => sum + t.amount))}', _history,
              () => _history = !_history),
          if (_history) ..._chargeRows(),
        ],
        _fold('更多选项', _more, () => _more = !_more),
        if (_more) ...[
          ColorSwatches(colors: _palette, value: _color, onChanged: (v) => setState(() => _color = v)),
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: const InputDecoration(labelText: '备注')),
        ],
      ],
    );
  }

  Widget _dropdown<T>(String label, T value, Map<T, String> options, ValueChanged<T> onChanged) =>
      DropdownButtonFormField<T>(
        isExpanded: true,
        initialValue: value,
        decoration: InputDecoration(labelText: label),
        items: [
          for (final option in options.entries)
            DropdownMenuItem(
              value: option.key,
              child: Text(option.value, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400)),
            ),
        ],
        onChanged: (v) {
          if (v != null) setState(() => onChanged(v));
        },
      );

  Widget _fold(String label, bool open, VoidCallback toggle) => InkWell(
        borderRadius: BorderRadius.circular(radiusControl),
        onTap: () => setState(toggle),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            Expanded(child: Text(label, style: TextStyle(fontSize: 13, color: context.colors.ink2).merge(numStyle))),
            Icon(open ? Icons.expand_less : Icons.expand_more, size: 18),
          ]),
        ),
      );

  /// 最近 12 笔，与上一笔金额不同时标出变化。
  List<Widget> _chargeRows() => [
        for (final (i, t) in _charges.take(12).indexed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Row(children: [
              Text('${t.time.year}/${t.time.month}/${t.time.day}', style: context.caption.merge(numStyle)),
              const Spacer(),
              if (i + 1 < _charges.length && _charges[i + 1].amount != t.amount)
                Text('${formatMoney(_charges[i + 1].amount)} → ', style: context.caption.merge(numStyle)),
              Text(formatMoney(t.amount), style: const TextStyle(fontSize: 13).merge(numStyle)),
            ]),
          ),
      ];
}

const _palette = [
  0xFF2F7D5B, 0xFF3B6AA8, 0xFFB8455C, 0xFFC46A24, 0xFF6A5ACD,
  0xFF2D8790, 0xFFB07D12, 0xFF5B6B80, 0xFFA8637D, 0xFF7D847F,
];

const _icons = [
  '🤖', '🎵', '📺', '☁️', '🎮', '📧', '🛡️', '🔑', '🎓', '💡',
  '📱', '🧑‍💻', '🌐', '🔔', '📦', '⭐', '🎧', '📸', '🗂️', '💳',
  '🚀', '🏃', '📰', '🔒', '🎨', '💰', '📊', '🧠', '☕', '🌙',
];
