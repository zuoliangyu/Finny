import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/data/subscription_repository.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 添加 / 编辑订阅的底部面板。
class SubscriptionSheet extends StatefulWidget {
  const SubscriptionSheet({super.key, required this.state, this.existing});
  final AppState state;
  final Subscription? existing;

  static Future<void> showDesktop(BuildContext context, AppState state, Subscription? sub) =>
      showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: FinnyColors.card,
          child: SizedBox(width: 480, child: SubscriptionSheet(state: state, existing: sub)),
        ),
      );

  @override
  State<SubscriptionSheet> createState() => _SubscriptionSheetState();
}

class _SubscriptionSheetState extends State<SubscriptionSheet> {
  late final TextEditingController _name;
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late String _icon;
  late int _color;
  late String _currency;
  late CycleUnit _cycleUnit;
  late final TextEditingController _interval;
  late int _categoryId;
  late DateTime _startDate;
  late bool _autoRecord;
  late SubStatus _status;
  bool _saving = false;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _name = TextEditingController(text: e?.name ?? '');
    _amount = TextEditingController(
        text: e == null ? '' : formatYuan(e.amountCents, grouping: false));
    _note = TextEditingController(text: e?.note ?? '');
    _icon = e?.icon ?? '📦';
    _color = e?.color ?? 0xFF2F7D5B;
    _currency = e?.currency ?? 'CNY';
    _cycleUnit = e?.cycleUnit ?? CycleUnit.month;
    _interval = TextEditingController(text: (e?.cycleEvery ?? 1).toString());
    _categoryId = e?.categoryId ?? state.categories.firstWhere((c) => c.isFallback).id;
    _startDate = e?.startDate ?? state.clock();
    _autoRecord = e?.autoRecord ?? true;
    _status = e?.status ?? SubStatus.active;
  }

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    _note.dispose();
    _interval.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final name = _name.text.trim();
    if (name.isEmpty) {
      showSnack(context, '请填写名称');
      return;
    }
    final cents = parseYuan(_amount.text);
    if (cents == null || cents <= 0) {
      showSnack(context, '请填写有效金额');
      return;
    }
    final interval = int.tryParse(_interval.text);
    if (interval == null || interval < 1 || interval > 9999) {
      showSnack(context, '周期请填写 1 至 9999 的整数');
      return;
    }
    setState(() => _saving = true);
    final today = state.clock();
    final nextDue = nextDueAfter(_startDate, _cycleUnit, interval, today);
    final draft = SubscriptionDraft(
      id: widget.existing?.id,
      name: name,
      icon: _icon,
      color: _color,
      amountCents: cents,
      currency: _currency,
      cycleUnit: _cycleUnit,
      cycleEvery: interval,
      startDate: _startDate,
      nextDue: nextDue,
      categoryId: _categoryId,
      note: _note.text.trim(),
      status: _status,
      autoRecord: _currency == 'CNY' && _autoRecord,
    );
    try {
      await state.saveSubscription(draft);
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showSnack(context, '保存失败，请核对订阅信息');
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这个订阅？'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除', style: TextStyle(color: FinnyColors.red))),
        ],
      ),
    );
    if (ok != true) return;
    await state.deleteSubscription(widget.existing!.id);
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isWideWindows(context)) Center(
              child: Container(
                width: 40, height: 5,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                    color: FinnyColors.line, borderRadius: BorderRadius.circular(9)),
              ),
            ),
            Row(children: [
              Expanded(child: Text(widget.existing == null ? '添加订阅' : '编辑订阅',
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700))),
              if (isWideWindows(context)) const CloseButton(),
            ]),
            const SizedBox(height: 16),
            // 图标 + 名称行
            Row(children: [
              GestureDetector(
                onTap: _pickIcon,
                child: Container(
                  width: 48, height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Color(_color),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(_icon, style: const TextStyle(fontSize: 24)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _name,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  decoration: const InputDecoration(hintText: '订阅名称'),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            // 颜色选择
            Wrap(spacing: 8, children: [
              for (final c in _palette)
                GestureDetector(
                  onTap: () => setState(() => _color = c),
                  child: Container(
                    width: 26, height: 26,
                    decoration: BoxDecoration(
                      color: Color(c),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: c == _color ? FinnyColors.ink : Colors.transparent, width: 2.5),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            // 金额 + 货币
            Row(children: [
              Expanded(
                flex: 2,
                child: TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(labelText: '金额'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: _currency,
                  decoration: const InputDecoration(labelText: '货币'),
                  items: const [
                    DropdownMenuItem(value: 'CNY', child: Text('CNY ¥')),
                    DropdownMenuItem(value: 'USD', child: Text('USD \$')),
                    DropdownMenuItem(value: 'EUR', child: Text('EUR €')),
                    DropdownMenuItem(value: 'GBP', child: Text('GBP £')),
                    DropdownMenuItem(value: 'JPY', child: Text('JPY ¥')),
                  ],
                  onChanged: (v) => setState(() => _currency = v!),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            // 周期
            Row(children: [
              Expanded(
                child: TextField(
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  controller: _interval,
                  decoration: const InputDecoration(labelText: '每'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<CycleUnit>(
                  initialValue: _cycleUnit,
                  decoration: const InputDecoration(labelText: '周期'),
                  items: [
                    for (final u in CycleUnit.values)
                      DropdownMenuItem(value: u, child: Text(u.label)),
                  ],
                  onChanged: (v) => setState(() => _cycleUnit = v!),
                ),
              ),
            ]),
            const SizedBox(height: 12),
            // 开始日期
            InkWell(
              onTap: _pickDate,
              child: InputDecorator(
                decoration: const InputDecoration(labelText: '首次扣款日'),
                child: Text(
                  '${_startDate.year}年${_startDate.month}月${_startDate.day}日',
                  style: const TextStyle(fontSize: 15),
                ),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<int>(
              initialValue: _categoryId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: '支出分类'),
              items: [
                for (final c in state.categories)
                  DropdownMenuItem(value: c.id, child: Text(c.name)),
              ],
              onChanged: (id) => setState(() => _categoryId = id!),
            ),
            const SizedBox(height: 10),
            // 备注
            TextField(controller: _note, decoration: const InputDecoration(labelText: '备注')),
            const SizedBox(height: 10),
            if (_currency != 'CNY')
              const Text('外币订阅到期后，请确认实付人民币金额再入账。',
                  style: TextStyle(color: FinnyColors.ink2, fontSize: 13))
            else Row(children: [
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('到期自动记账', style: TextStyle(fontSize: 15)),
                  Text('打开应用时入账，多期积压时逐笔确认',
                      style: TextStyle(fontSize: 12, color: FinnyColors.ink3)),
                ]),
              ),
              Switch(
                value: _autoRecord,
                activeThumbColor: Colors.white,
                activeTrackColor: FinnyColors.green,
                onChanged: (v) => setState(() => _autoRecord = v),
              ),
            ]),
            if (widget.existing != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(children: [
                  const Expanded(child: Text('暂停订阅', style: TextStyle(fontSize: 15))),
                  Switch(
                    value: _status == SubStatus.paused,
                    activeThumbColor: Colors.white,
                    activeTrackColor: FinnyColors.orange,
                    onChanged: (v) =>
                        setState(() => _status = v ? SubStatus.paused : SubStatus.active),
                  ),
                ]),
              ),
            const SizedBox(height: 16),
            Row(children: [
              if (widget.existing != null) ...[
                SizedBox(
                  height: 50,
                  child: OutlinedButton(
                    onPressed: _delete,
                    style: OutlinedButton.styleFrom(
                        foregroundColor: FinnyColors.red,
                        side: const BorderSide(color: Color(0xFFF0C9C3)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16))),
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
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16))),
                    child: const Text('保存', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(
      context: context,
      initialDate: _startDate,
      firstDate: DateTime(2010),
      lastDate: DateTime(state.clock().year + 5),
    );
    if (d != null) setState(() => _startDate = d);
  }

  Future<void> _pickIcon() async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择图标'),
        content: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final e in _commonIcons)
              GestureDetector(
                onTap: () => Navigator.pop(context, e),
                child: Container(
                  width: 44, height: 44,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: FinnyColors.bg,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(e, style: const TextStyle(fontSize: 24)),
                ),
              ),
          ],
        ),
      ),
    );
    if (result != null) setState(() => _icon = result);
  }
}

const _palette = [
  0xFF2F7D5B, 0xFF3B6AA8, 0xFFB8455C, 0xFFC46A24, 0xFF6A5ACD,
  0xFF2D8790, 0xFFB07D12, 0xFF5B6B80, 0xFFA8637D, 0xFF7D847F,
];

const _commonIcons = [
  '🤖', '🎵', '📺', '☁️', '🎮', '📧', '🛡️', '🔑', '🎓', '💡',
  '📱', '🧑‍💻', '🌐', '🔔', '📦', '⭐', '🎧', '📸', '🗂️', '💳',
  '🚀', '🏃', '📰', '🔒', '🎨', '💰', '📊', '🧠', '☕', '🌙',
];
