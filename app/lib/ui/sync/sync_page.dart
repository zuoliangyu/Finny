import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:material_ui/material_ui.dart';

import 'package:finny/services/sync/sync_config.dart';
import 'package:finny/services/sync/sync_controller.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class SyncPage extends StatefulWidget {
  const SyncPage({super.key, required this.state});
  final AppState state;

  @override
  State<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends State<SyncPage> {
  final _endpoint = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _passphrase = TextEditingController();
  SyncController get _sync => widget.state.sync;
  SyncConfig? _saved;
  bool _custom = false;
  bool _loading = true;
  bool _working = false;
  bool _readFailed = false;
  String? _error;

  bool get _busy => _loading || _working || _sync.busy;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _username.dispose();
    _password.dispose();
    _passphrase.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      _saved = await SyncConfig.load();
      _readFailed = false;
    } catch (_) {
      _readFailed = true;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _run(Future<void> Function() operation, {bool syncing = false}) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _working = true;
    });
    try {
      await operation();
    } catch (_) {
      if (mounted && (!syncing || _sync.status.isEmpty)) _error = '操作失败，请检查连接和本机密钥库后重试。';
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _clearFields() {
    _endpoint.clear();
    _username.clear();
    _password.clear();
    _passphrase.clear();
    _custom = false;
  }

  Future<void> _preview() async {
    final config =
        _saved ??
        SyncConfig(
          endpoint: _custom ? _endpoint.text.trim() : SyncConfig.jianguoyun,
          username: _username.text.trim(),
          password: _password.text,
          passphrase: _passphrase.text,
          autoSync: false,
        );
    if (config.validationError != null) {
      _error = config.validationError;
      return;
    }
    FocusScope.of(context).unfocus();
    final preview = await _sync.preview(config);
    var submitted = false;
    try {
      if (!mounted) return;
      final choices = await showDialog<Map<String, bool>>(
        context: context,
        builder: (_) => _Review(preview: preview),
      );
      if (choices == null || !mounted) return;
      submitted = true;
      await _sync.confirm(preview, choices);
      if (!mounted) return;
      _clearFields();
      await _load();
    } finally {
      if (!submitted) preview.close();
    }
  }

  Future<void> _disconnect() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('断开同步？'),
        content: const Text('会清除此设备保存的账号、应用密码和加密口令。本机和云端的账本都会保留。请先妥善保管加密口令。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('断开', style: TextStyle(color: FinnyColors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _sync.disconnect();
    if (!mounted) return;
    _clearFields();
    await _load();
  }

  static const _hint = TextStyle(fontSize: 13, color: FinnyColors.ink2, height: 1.6);

  Widget _field(TextEditingController controller, String label, {bool secret = false}) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextField(
      enabled: !_busy,
      controller: controller,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget _setup() => FCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('坚果云')),
            ButtonSegment(value: true, label: Text('自定义 WebDAV')),
          ],
          showSelectedIcon: false,
          selected: {_custom},
          onSelectionChanged: _busy
              ? null
              : (v) => setState(() {
                  _clearFields();
                  _custom = v.single;
                }),
        ),
        if (_custom) ...[
          _field(_endpoint, 'HTTPS 目录地址'),
          if (kReleaseMode) const Text('Finny 会在此目录下创建 Finny 文件夹。', style: _hint),
        ] else
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text('登录坚果云官网，在「账户信息 → 安全选项 → 第三方应用管理」中为 Finny 添加应用密码。', style: _hint),
          ),
        if (!kReleaseMode) const Text('开发版使用独立的 Finny-Dev 云端目录。', style: _hint),
        _field(_username, _custom ? 'WebDAV 账号' : '坚果云账号'),
        _field(_password, '应用密码', secret: true),
        _field(_passphrase, '同步加密口令（至少 12 个字符）', secret: true),
        const SizedBox(height: 10),
        const Text('应用密码用于连接云端。请另设加密口令，各设备须使用相同口令。忘记口令将无法解密云端账本。同步凭据保存在本机系统密钥库，不随账本备份。', style: _hint),
      ],
    ),
  );

  Widget _account(SyncConfig config) => FCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          config.endpoint == SyncConfig.jianguoyun ? '坚果云' : 'WebDAV',
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
        Text(config.username),
        Text(config.endpoint, style: _hint),
        const SizedBox(height: 12),
        const Divider(),
        Row(
          children: [
            const Expanded(child: Text('自动同步')),
            Switch(
              value: config.autoSync,
              onChanged: _busy
                  ? null
                  : (enabled) => _run(() async {
                      await _sync.setAutoSync(enabled);
                      if (mounted) await _load();
                    }),
            ),
          ],
        ),
        const Text('开启后会在启动、回到前台或账本变更后同步，并在前台定时重试。发生冲突时，请手动预览并选择保留的内容。', style: _hint),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _sync,
    builder: (context, _) {
      final saved = _saved;
      final last = _sync.lastSuccess?.toLocal();
      return PopScope(
        canPop: !_working,
        child: Scaffold(
          appBar: AppBar(title: const Text('个人同步')),
          body: Narrow(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
              children: [
                if (_loading)
                  const LinearProgressIndicator()
                else if (_readFailed) ...[
                  const Text('无法读取本机密钥库，暂时无法加载同步配置。'),
                  TextButton(onPressed: _busy ? null : () => _run(_load), child: const Text('重试')),
                ] else ...[
                  if (saved == null) _setup() else _account(saved),
                  FilledButton(
                    onPressed: _busy ? null : () => _run(_preview, syncing: true),
                    child: Text(_busy ? '处理中…' : '预览同步'),
                  ),
                  const SizedBox(height: 8),
                  if (saved == null)
                    const Text(
                      '请使用自己的网盘。预览仅检查云端账本，确认后才会合并并保存配置。各设备分别上传一个加密文件，按记录版本合并。自动同步默认关闭。',
                      style: _hint,
                    ),
                  if (last != null) Text('上次同步成功　${last.toString().substring(0, 16)}', style: _hint),
                  if (_error != null || _sync.status.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        _error ?? _sync.status,
                        style: _hint.copyWith(color: _error == null ? FinnyColors.ink : FinnyColors.red),
                      ),
                    ),
                ],
                if (saved != null || _readFailed)
                  TextButton(
                    onPressed: _busy ? null : () => _run(_disconnect),
                    child: const Text('断开同步', style: TextStyle(color: FinnyColors.red)),
                  ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _Review extends StatefulWidget {
  const _Review({required this.preview});
  final SyncPreview preview;

  @override
  State<_Review> createState() => _ReviewState();
}

class _ReviewState extends State<_Review> {
  final _choices = <String, bool>{};

  Widget _option(SyncConflict item, bool local) {
    final selected = _choices[item.key] == local;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
      selected: selected,
      title: Text(local ? '版本一' : '版本二'),
      subtitle: Text(local ? item.local : item.remote),
      onTap: () => setState(() => _choices[item.key] = local),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.preview;
    final left = p.conflicts.length - _choices.length;
    return AlertDialog(
      title: const Text('同步预览'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('本机 ${p.localCount} 笔 · 云端 ${p.remoteCount} 笔'),
            Text(left > 0 ? '选择冲突版本后显示合计' : '预计合并后 ${p.countWith(_choices)} 笔'),
            const SizedBox(height: 8),
            const Text('确认后会更新本机账本，并将合并结果加密上传至云端。'),
            if (p.conflicts.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text('请逐项选择保留的内容，剩余 $left 项', style: const TextStyle(color: FinnyColors.orangeText)),
              for (final item in p.conflicts) ...[
                const Divider(height: 28),
                Text(item.title, style: const TextStyle(fontWeight: FontWeight.w700)),
                _option(item, true),
                _option(item, false),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: left == 0 ? () => Navigator.pop(context, _choices) : null,
          child: const Text('确认同步'),
        ),
      ],
    );
  }
}
