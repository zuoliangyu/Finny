import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/services/ai/ai_scan.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class AiScanPage extends StatefulWidget {
  const AiScanPage({super.key, required this.state});
  final AppState state;

  @override
  State<AiScanPage> createState() => _AiScanPageState();
}

class _AiScanPageState extends State<AiScanPage> {
  AiScan? _scan;
  bool _running = false;
  bool _saving = false;
  bool _finished = false;
  String? _error;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _scan?.stop();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _error = null;
      _scan = null;
      _finished = false;
    });
    try {
      final plan = await widget.state.prepareAiScan();
      if (mounted) setState(() => _scan = plan);
    } catch (_) {
      if (mounted) setState(() => _error = '无法读取待扫描账单，请检查 AI 配置后重试');
    }
  }

  Future<void> _start(AiScan scan, {bool retry = false}) async {
    if (_running || _saving) return;
    setState(() {
      _running = true;
      _finished = false;
      _error = null;
    });
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    try {
      void progress() {
        if (mounted) setState(() {});
      }
      if (retry) {
        await scan.retryFailed(progress);
      } else {
        await scan.run(progress);
      }
    } catch (_) {
      _error = '扫描已中断，请检查接口配置';
    } finally {
      _ticker?.cancel();
      if (mounted) {
        setState(() {
          _running = false;
          _finished = true;
        });
      }
    }
  }

  Future<void> _apply(AiScan scan) async {
    if (_saving || _running) return;
    setState(() => _saving = true);
    try {
      final saved = await scan.apply();
      await widget.state.reload();
      if (!mounted) return;
      final stale = scan.results.length - saved;
      showSnack(context, '已标记 $saved 笔${stale > 0 ? '，跳过已变动的 $stale 笔' : ''}');
      await _load();
    } catch (_) {
      if (mounted) showSnack(context, '保存未完成，请检查账本后重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scan = _scan;
    final unsaved = _finished && scan != null && scan.results.isNotEmpty;
    return PopScope<Object?>(
      canPop: !_running && !_saving && !unsaved,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (_running || _saving) {
          showSnack(context, _running ? '扫描还在进行，请先停止' : '正在保存，请稍候');
          return;
        }
        final leave = await confirmDialog(context,
            title: '放弃扫描结果？', content: '已识别的 ${scan!.results.length} 笔还没有保存，再次扫描可能产生费用。',
            action: '放弃', danger: true);
        if (leave && context.mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('AI 全量扫描')),
        body: SafeArea(
          child: Narrow(
            child: scan == null
                ? Center(child: _error == null
                    ? const CircularProgressIndicator()
                    : TextButton(onPressed: _load, child: Text(_error!)))
                : _finished ? _review(scan) : _overview(scan),
          ),
        ),
      ),
    );
  }

  String _speed(AiScan scan) {
    final seconds = scan.remainingSeconds;
    if (seconds == null) return '正在估算速度…';
    final time = seconds < 60 ? '$seconds 秒' : '${seconds ~/ 60} 分 ${seconds % 60} 秒';
    return '平均 ${scan.notesPerSecond.toStringAsFixed(1)} 条备注/秒 · 预计剩余 $time';
  }

  Widget _overview(AiScan scan) {
    final host = Uri.tryParse(scan.config.baseUrl.trim())?.host ?? '';
    final title = scan.retrying
        ? '已重试 ${scan.processedNotes} / ${scan.requestCount} 条备注'
        : _running ? '已处理 ${scan.completed} / ${scan.total} 笔' : '待扫描 ${scan.total} 笔';
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Text(scan.retrying ? '只重试失败项，保留已有结果和勾选状态。'
              : '全账本已跳过 ${scan.skipped} 笔，包含已识别、手动分类和无备注记录。'),
          if (_running) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(value: scan.retrying
                ? scan.processedNotes / scan.requestCount : scan.completed / scan.total),
            const SizedBox(height: 8),
            Text(scan.retrying ? '累计成功 ${scan.results.length} 笔，仍有 ${scan.failed} 笔未成功'
                : '成功 ${scan.results.length} 笔，失败 ${scan.failed} 笔'),
            const SizedBox(height: 6),
            Text('已完成 ${scan.requests - scan.inFlight} / ${scan.batchCount} 批 · 当前并发 ${scan.inFlight}'),
            if (!scan.stopped && !scan.failedRepeatedly)
              Text(scan.waitSeconds > 0 ? '接口限流，${scan.waitSeconds} 秒后继续' : _speed(scan),
                  style: context.caption),
            if (scan.concurrency < scan.config.scanConcurrency)
              Text('本轮并发已降至 ${scan.concurrency}', style: TextStyle(color: context.colors.orangeText)),
            ..._failures(scan),
          ],
        ])),
        if (scan.total > 0) ...[
          Text('${scan.config.label} · ${scan.config.primary.label}',
              style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('$host  /  ${scan.config.model}'),
          const SizedBox(height: 8),
          Text('去重后有 ${scan.requestCount} 条备注，每批最多 ${scan.batchSize} 条，共 ${scan.batchCount} 批，'
              '最多同时发送 ${scan.config.scanConcurrency} 批，每次请求超时 ${scan.config.scanTimeoutSeconds} 秒。'),
          const SizedBox(height: 8),
          const Text('开始后会分批发送备注、临时编号和分类名称。备注可能包含金额等隐私信息。'
              '首选接口不支持时会尝试同一配置的 Chat，可能产生额外请求和费用。'),
          const SizedBox(height: 10),
          const Text('扫描包含导入、订阅、关键词和历史分类，不受单笔记账的本地优先开关影响。'
              '旧版导入时手选的分类可能无法区分，请在提交前核对。'),
          const SizedBox(height: 18),
          if (_running)
            OutlinedButton(
              onPressed: scan.stopped || scan.failedRepeatedly ? null : () => setState(scan.stop),
              child: Text(scan.stopped || scan.failedRepeatedly ? '等待已发送的请求结束…' : '停止并预览已有结果'),
            )
          else
            FilledButton(onPressed: () => _start(scan), child: const Text('开始扫描')),
        ] else
          const Center(child: Text('没有需要扫描的账单')),
      ],
    );
  }

  List<Widget> _failures(AiScan scan) => [
    if (scan.failed > 0) ...[
      const SizedBox(height: 10),
      const Text('失败原因', style: TextStyle(fontWeight: FontWeight.w600)),
      for (final entry in scan.failureReasons.entries)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: SelectableText('${entry.value} 笔 · ${entry.key}',
              style: TextStyle(fontSize: 13, color: context.colors.orangeText)),
        ),
    ],
  ];

  Widget _review(AiScan scan) {
    final changes = scan.results.where((r) => r.changed).toList();
    final accepted = changes.where((r) => r.accept).length;
    final pending = scan.total - scan.completed;
    return Column(children: [
      Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: changes.length + 1,
          itemBuilder: (context, i) {
            if (i == 0) {
              return FCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('识别成功 ${scan.results.length} 笔',
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                Text('建议调整 ${changes.length} 笔，分类一致 ${scan.results.length - changes.length} 笔'),
                if (scan.failed > 0 || pending > 0)
                  Text('失败 ${scan.failed} 笔，未扫描 $pending 笔。'),
                if (scan.failedRepeatedly || _error != null)
                  Text(_error ?? '连续 3 次识别失败，已暂停派发新批次。',
                      style: TextStyle(color: context.colors.orangeText)),
                ..._failures(scan),
                if (scan.failed > 0) ...[
                  const SizedBox(height: 8),
                  Text('只重发 ${scan.failedNoteCount} 条失败备注，可能产生费用。未扫描的记录不参与重试。',
                      style: context.caption),
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    onPressed: _saving ? null : () => _start(scan, retry: true),
                    icon: const Icon(Icons.refresh, size: 18),
                    label: Text('仅重试失败项（${scan.failed} 笔）'),
                  ),
                ],
                if (scan.results.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  const Text('取消勾选可保留原分类。确认后，所有成功记录都会带上 AI 标记，下次不再扫描。'),
                ],
              ]));
            }
            final item = changes[i - 1];
            final t = item.txn;
            return CheckboxListTile(
              value: item.accept,
              onChanged: _saving ? null : (value) => setState(() => item.accept = value == true),
              title: Text(t.note, maxLines: 2, overflow: TextOverflow.ellipsis),
              subtitle: Text('${t.time.year}/${t.time.month}/${t.time.day}  ¥${formatYuan(t.amount)}\n'
                  '${item.original.name} → ${item.proposed.name}${item.accept ? '' : '（保留原分类）'}'),
            );
          },
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: SizedBox(width: double.infinity, child: scan.results.isEmpty
            ? OutlinedButton(onPressed: _load, child: const Text('重新检查待扫描账单'))
            : FilledButton(
                onPressed: _saving ? null : () => _apply(scan),
                child: Text(_saving ? '保存中…' : '确认标记 ${scan.results.length} 笔，改分类 $accepted 笔'),
              )),
      ),
    ]);
  }
}
