import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/period.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/ai/spending_summary.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

/// 两种模式共享输入位置，但使用独立草稿和提交入口。
class LedgerComposer extends StatefulWidget {
  LedgerComposer({
    super.key, required this.state, required this.entry, required this.focus,
    required this.recording, required this.onRecord, required this.onMonth, required this.onSettings,
    this.available, this.clientFactory,
  }) : period = state.selectedPeriod, config = state.settings.activeAi;

  final AppState state;

  /// 窄屏上整个输入栏最多能占的高度，已扣除键盘。
  final double? available;
  final Period period;
  final AiConfig? config;
  final TextEditingController entry;
  final FocusNode focus;
  final bool recording;
  final VoidCallback onRecord, onMonth, onSettings;
  final AiClassifierClient Function(AiConfig)? clientFactory;

  @override
  State<LedgerComposer> createState() => _LedgerComposerState();
}

class _LedgerComposerState extends State<LedgerComposer> with AutomaticKeepAliveClientMixin {
  final _question = TextEditingController();
  final _turns = <AiTurn>[];
  AiClassifierClient? _client;
  bool _asking = false, _expanded = false;
  String? _pending, _error;

  @override
  bool get wantKeepAlive => true;

  bool get _configured => widget.config?.isComplete == true;

  @override
  void didUpdateWidget(LedgerComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.period != oldWidget.period || widget.config != oldWidget.config) _clear();
  }

  void _clear() {
    _client?.close();
    _client = null;
    _pending = null;
    _error = null;
    _turns.clear();
    _question.clear();
  }

  @override
  void dispose() {
    _client?.close();
    _question.dispose();
    super.dispose();
  }

  void _mode(bool ask) {
    setState(() {
      _asking = ask;
      _expanded = ask;
    });
    if (ask && isWide(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _expanded) Scrollable.ensureVisible(context, alignment: 0.45);
      });
    }
  }

  /// 收起后回到记账，避免接着输入的账单被当成问题发出去。对话和草稿保留。
  void _collapse() {
    widget.focus.unfocus();
    _mode(false);
  }

  bool _sameScope(AiConfig config, Period period) =>
      mounted && widget.state.settings.activeAi == config && widget.state.selectedPeriod == period;

  Future<void> _send() async {
    if (!_asking || _pending != null) return;
    final config = widget.config;
    final text = _question.text.trim();
    final period = widget.period;
    if (config == null || !config.isComplete || text.isEmpty) {
      _mode(true);
      return;
    }
    widget.focus.unfocus();
    final client = widget.clientFactory?.call(config) ??
        AiClassifierClient(config, timeout: const Duration(seconds: 60));
    _client = client;
    setState(() {
      _expanded = true;
      _pending = text;
      _error = null;
      _question.clear();
    });
    try {
      final summary = await spendingSummary(widget.state);
      if (!_sameScope(config, period) || _client != client) return;
      final answer = await client.askAboutSpending(text, summary, _turns);
      if (_sameScope(config, period) && _client == client) {
        _turns.add((question: text, answer: answer));
      }
    } catch (e) {
      if (_sameScope(config, period) && _client == client) {
        _question.text = text;
        _error = (e is AiException ? e.scanReason : null) ?? '未能完成分析，请检查账本或 AI 配置';
      }
    } finally {
      if (mounted && _client == client) {
        client.close();
        setState(() {
          _client = null;
          _pending = null;
        });
      }
    }
  }

  Future<void> _scope() async {
    final config = widget.config;
    final period = widget.period;
    if (config == null) return;
    final List<String> summary;
    try {
      summary = await spendingSummary(widget.state);
    } catch (_) {
      if (mounted) showSnack(context, '汇总暂不可用，请稍后再试');
      return;
    }
    if (!mounted || !_sameScope(config, period)) return;
    final host = Uri.tryParse(config.baseUrl)?.host ?? '';
    await showDialog<void>(context: context, builder: (context) => AlertDialog(
      title: const Text('发送范围'),
      scrollable: true,
      content: SizedBox(width: 420, child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$host · ${config.model}', style: TextStyle(color: context.colors.accent)),
          const SizedBox(height: 10),
          Text('发送时会附上你的问题、最近 ${math.min(_turns.length, maxQuestionHistory)} 轮对话和以下汇总。'
              '不附带逐笔账单或备注。请勿在问题中输入敏感信息。切换月份或 AI 配置会清空对话。'),
          const Divider(height: 24),
          SelectableText(summary.join('\n\n'), style: const TextStyle(fontSize: 14, height: 1.5)),
        ],
      )),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('知道了'))],
    ));
  }

  Widget _modeButton(String label, bool ask) {
    final active = _asking == ask;
    final c = context.colors;
    return Semantics(
      selected: active,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(radiusTag),
        onTap: widget.recording ? null : () => _mode(ask),
        child: Container(
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          height: 32,
          decoration: BoxDecoration(
            color: active ? c.muted : null,
            borderRadius: BorderRadius.circular(radiusTag),
          ),
          child: Text(label, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
              color: active ? c.ink : c.ink3)),
        ),
      ),
    );
  }

  Widget _bubble(String text, {bool mine = false}) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: mine ? context.colors.accentSoft : context.colors.muted,
        borderRadius: BorderRadius.circular(radiusControl),
      ),
      child: SelectableText(text, style: TextStyle(fontSize: 14, height: 1.55, color: context.colors.ink)),
    ),
  );

  Widget _suggestion(String text) => InkWell(
    borderRadius: BorderRadius.circular(radiusControl),
    onTap: () {
      _question.text = text;
      widget.focus.requestFocus();
    },
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
      child: Row(children: [
        Icon(Icons.arrow_outward_rounded, size: 16, color: context.colors.ink3),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 14))),
      ]),
    ),
  );

  Widget _panel(double height) => SizedBox(height: height, child: Column(children: [
    Row(children: [
      Expanded(child: TextButton(
        onPressed: _pending == null ? widget.onMonth : null,
        style: TextButton.styleFrom(alignment: Alignment.centerLeft, padding: const EdgeInsets.symmetric(horizontal: 6)),
        child: Text('${widget.period.historyLabel} ▾', overflow: TextOverflow.ellipsis),
      )),
      if (_configured)
        TextButton(onPressed: _scope, child: const Text('发送范围')),
      if (_turns.isNotEmpty || _pending != null || _error != null)
        IconButton(tooltip: '清空对话', onPressed: () => setState(_clear), icon: const Icon(Icons.delete_outline, size: 19)),
      IconButton(tooltip: '收起对话', onPressed: _collapse, icon: const Icon(Icons.keyboard_arrow_down)),
    ]),
    Expanded(child: SingleChildScrollView(
      reverse: true,
      primary: false,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (!_configured) ...[
          const Text('选择 AI 配置后，就能分析这个月的消费。'),
          TextButton(onPressed: widget.onSettings, child: const Text('前往设置')),
        ] else ...[
          if (_turns.isEmpty && _pending == null && _error == null) ...[
            const Text('想了解哪些开销？', style: titleStyle),
            const SizedBox(height: 6),
            _suggestion('这期钱主要花在哪儿了？'),
            _suggestion('和上期相比，哪些开销变化最大？'),
            if (widget.state.viewingCurrent) _suggestion('上周花了多少钱？'),
            _suggestion('帮我分析预算和订阅，哪里可以省？'),
          ],
          for (final turn in _turns) ...[_bubble(turn.question, mine: true), _bubble(turn.answer)],
          if (_pending != null) ...[
            _bubble(_pending!, mine: true),
            const LinearProgressIndicator(),
          ],
          if (_error != null) Text(_error!, style: TextStyle(color: context.colors.red)),
        ],
      ]),
    )),
    if (_configured && height >= 118) Padding(
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
      child: Text('发送至 ${Uri.tryParse(widget.config!.baseUrl)?.host ?? ''} · 问题、近期对话和汇总',
          overflow: TextOverflow.ellipsis, style: context.caption),
    ),
    const Divider(height: 1),
  ]));

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final wide = isWide(context);
    final field = math.max(48.0, MediaQuery.textScalerOf(context).scale(15) * 1.5 + 16);
    final room = (widget.available ?? MediaQuery.sizeOf(context).height) - field - 12;
    // 高度不够时先让出内容区，顶部的月份和收起按钮始终可见。
    final height = wide ? 330.0 : (room - 24).clamp(56.0, 396.0);
    final busy = _asking ? _pending != null : widget.recording;
    final c = context.colors;
    final composer = GestureDetector(
      onVerticalDragEnd: wide ? null : (event) {
        final speed = event.primaryVelocity ?? 0;
        if (speed < 0) _mode(true);
        if (speed > 0) _collapse();
      },
      child: Material(
        color: c.surface,
        elevation: wide ? 0 : 6,
        shadowColor: const Color(0x33000000),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusCard),
          side: BorderSide(color: c.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (!wide && !_expanded)
              InkWell(
                onTap: () => _mode(true),
                child: SizedBox(width: 64, height: 18,
                    child: Icon(Icons.keyboard_arrow_up_rounded, size: 18, color: c.ink3)),
              ),
            if (_expanded) _panel(height),
            Row(children: [
              _modeButton('记账', false),
              _modeButton('问 AI', true),
              const SizedBox(width: 6),
              Expanded(child: TextField(
                controller: _asking ? _question : widget.entry,
                focusNode: widget.focus,
                // 触屏设备打开应用时不自动弹出键盘。
                autofocus: wide && isDesktop,
                readOnly: busy,
                onTap: _asking && !_expanded ? () => _mode(true) : null,
                textInputAction: _asking ? TextInputAction.send : TextInputAction.done,
                onSubmitted: (_) {
                  if (_asking) {
                    _send();
                  } else if (widget.entry.text.trim().isNotEmpty) {
                    // 空着按「完成」只收起键盘，点加号才打开空白面板。
                    widget.onRecord();
                  }
                },
                style: const TextStyle(fontSize: 15),
                decoration: plainInput.copyWith(
                    hintText: _asking ? '问问本期消费…' : '记一笔，例如：午饭 35'),
              )),
              const SizedBox(width: 4),
              IconButton.filled(
                tooltip: _asking ? '发送问题' : '记一笔',
                onPressed: busy ? null : _asking ? _send : widget.onRecord,
                style: IconButton.styleFrom(backgroundColor: c.accent, foregroundColor: c.onAccent),
                icon: _asking && busy
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(_asking ? Icons.arrow_upward_rounded : Icons.add),
              ),
            ]),
          ]),
        ),
      ),
    );
    // 返回键先收起对话，再退出应用。
    return PopScope<Object?>(
      canPop: !_expanded,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _collapse();
      },
      child: composer,
    );
  }
}
