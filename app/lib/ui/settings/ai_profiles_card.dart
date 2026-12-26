import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/ai/ai_presets.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

class AiProfilesCard extends StatefulWidget {
  const AiProfilesCard({super.key, required this.state, this.modelClient});
  final AppState state;
  final AiClassifierClient Function(AiConfig)? modelClient;

  @override
  State<AiProfilesCard> createState() => _AiProfilesCardState();
}

class _AiProfilesCardState extends State<AiProfilesCard> {
  bool _saving = false;

  Future<void> _select(String id) async {
    if (_saving || widget.state.settings.activeAiId == id) return;
    setState(() => _saving = true);
    try {
      await widget.state.updateSettings(widget.state.settings.copyWith(activeAiId: id));
    } catch (_) {
      if (mounted) showSnack(context, '切换失败，请检查本机密钥库');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _edit([AiConfig? existing]) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _Editor(state: widget.state, existing: existing, modelClient: widget.modelClient),
    );
  }

  Future<void> _reset() async {
    final ok = await confirmDialog(
      context,
      title: '清除并重新配置？',
      content: '会清除此设备保存的全部 AI 配置，以及同步账号、应用密码和加密口令。账本不受影响。建议先重启应用再试。',
      action: '清除',
      danger: true,
    );
    if (!ok || !mounted) return;
    setState(() => _saving = true);
    try {
      await widget.state.clearVault();
      if (mounted) showSnack(context, '已清除，请重新填写 AI 和同步配置');
    } catch (_) {
      if (mounted) showSnack(context, '清除失败，请重启手机后再试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state.settings;
    // 只有 Android 的密钥会永久失效，其他系统解锁密钥库后即可恢复。
    final resettable = s.vaultUnavailable && defaultTargetPlatform == TargetPlatform.android;
    return Column(children: [
      SectionTitle(
        'AI 配置',
        trailing: TextButton(onPressed: _saving ? null : () => _edit(), child: const Text('添加配置')),
      ),
      FCard(
        padding: EdgeInsets.zero,
        child: Column(children: [
          if (s.aiProfiles.isEmpty)
            ListTile(
              title: Text(s.vaultUnavailable ? '无法读取本机密钥库' : '未启用'),
              subtitle: Text(s.vaultUnavailable
                  ? Platform.isLinux
                      ? '请确认 GNOME Keyring 或 KWallet 已运行并解锁，再重启应用'
                      : '已有的 AI 配置没有丢失，请重启应用后再试'
                  : '只用本地分类也能记账，添加后可自动分类和提问'),
              trailing: resettable
                  ? TextButton(onPressed: _saving ? null : _reset, child: const Text('清除'))
                  : null,
            )
          else ...[
            for (final c in s.aiProfiles)
              ListTile(
                selected: c.id == s.activeAiId,
                leading: Icon(c.id == s.activeAiId ? Icons.radio_button_checked : Icons.radio_button_unchecked),
                title: Row(children: [
                  Flexible(child: Text(c.label, maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (c.id == s.activeAiId && c.isComplete) const SourceTag('当前'),
                ]),
                subtitle: Text(c.isComplete ? '${c.model} · ${c.primary.label}' : '请补全配置',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  tooltip: '编辑 ${c.label}',
                  icon: const Icon(Icons.edit_outlined, size: 19),
                  onPressed: _saving ? null : () => _edit(c),
                ),
                onTap: _saving ? null : () => c.isComplete ? _select(c.id) : _edit(c),
              ),
            const Divider(height: 1),
            ListTile(
              leading: Icon(s.activeAiId.isEmpty ? Icons.radio_button_checked : Icons.radio_button_unchecked),
              selected: s.activeAiId.isEmpty,
              title: const Text('仅用本地分类'),
              onTap: _saving ? null : () => _select(''),
            ),
          ],
        ]),
      ),
    ]);
  }
}

class _Editor extends StatefulWidget {
  const _Editor({required this.state, required this.existing, this.modelClient});
  final AppState state;
  final AiConfig? existing;
  final AiClassifierClient Function(AiConfig)? modelClient;

  @override
  State<_Editor> createState() => _EditorState();
}

class _EditorState extends State<_Editor> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _base = TextEditingController(text: widget.existing?.baseUrl);
  late final _key = TextEditingController(text: widget.existing?.apiKey);
  late final _model = TextEditingController(text: widget.existing?.model);
  late int _concurrency = widget.existing?.scanConcurrency ?? AiConfig.defaultConcurrency;
  late int _batchSize = widget.existing?.scanBatchSize ?? AiConfig.defaultBatchSize;
  late final _timeout = TextEditingController(
    text: (widget.existing?.scanTimeoutSeconds ?? AiConfig.defaultScanTimeoutSeconds).toString(),
  );
  late AiPreset? _preset = AiPreset.find(widget.existing?.presetId ?? '');
  late final _id = widget.existing?.id ?? DateTime.now().microsecondsSinceEpoch.toString();
  bool _visible = false;
  bool _busy = false;
  String? _message;
  bool _ok = false;
  Timer? _debounce;
  AiClassifierClient? _listing;
  List<String>? _remoteModels;
  String? _listHint;
  bool _autoFilled = false;

  List<String> get _models => _remoteModels ?? _preset?.models ?? const [];

  int? get _timeoutSeconds => int.tryParse(_timeout.text.trim(), radix: 10);

  AiConfig get _config => AiConfig(
    id: _id, name: _name.text.trim(), presetId: _preset?.id ?? '',
    baseUrl: _base.text.trim(), model: _model.text.trim(), apiKey: _key.text.trim(),
    scanConcurrency: _concurrency, scanBatchSize: _batchSize,
    scanTimeoutSeconds: _timeoutSeconds,
  );

  bool get _dirty => widget.existing == null
      ? [_name, _base, _key, _model].any((field) => field.text.trim().isNotEmpty)
      : _config != widget.existing;

  @override
  void dispose() {
    _cancelList();
    for (final field in [_name, _base, _key, _model, _timeout]) {
      field.dispose();
    }
    super.dispose();
  }

  void _cancelList() {
    _debounce?.cancel();
    _listing?.close();
    _listing = null;
  }

  void _resetModels({bool fetch = true}) {
    _cancelList();
    _remoteModels = null;
    _listHint = null;
    if (_autoFilled) _model.clear();
    _autoFilled = false;
    final address = Uri.tryParse(_base.text.trim());
    if (fetch && address != null && address.host.isNotEmpty) {
      _debounce = Timer(const Duration(milliseconds: 800), _fetchModels);
    }
  }

  Future<void> _fetchModels() async {
    if (_busy || _listing != null) return;
    _debounce?.cancel();
    final config = _config;
    final client = widget.modelClient?.call(config) ??
        AiClassifierClient(config, timeout: const Duration(seconds: 8));
    setState(() {
      _listing = client;
      _listHint = null;
    });
    try {
      final models = await client.listModels();
      if (!mounted || _listing != client) return;
      _remoteModels = models;
      if (models.length == 1 && _model.text.trim().isEmpty) {
        _model.text = models.single;
        _autoFilled = true;
        _message = null;
      }
    } on AiException catch (e) {
      if (mounted && _listing == client) _listHint = e.message;
    } catch (_) {
      if (mounted && _listing == client) _listHint = '获取模型失败';
    } finally {
      if (mounted && _listing == client) {
        client.close();
        setState(() => _listing = null);
      }
    }
  }

  Future<void> _chooseModel() async {
    if (_models.isEmpty || (_remoteModels == null && _key.text.trim().isNotEmpty && _listHint == null)) {
      await _fetchModels();
    }
    if (!mounted || _models.isEmpty || _busy) return;
    final models = _models;
    final selected = await showDialog<String>(
      context: context,
      builder: (_) => _ModelPicker(models: models, current: _model.text.trim()),
    );
    if (!mounted || selected == null) return;
    setState(() {
      _autoFilled = false;
      _model.text = selected;
      _message = null;
    });
  }

  Future<void> _pick() async {
    final id = await showDialog<String>(context: context, builder: (_) => const _PresetPicker());
    if (!mounted || id == null || id == _preset?.id) return;
    final next = AiPreset.find(id);
    setState(() {
      _resetModels(fetch: false);
      if (_name.text.isEmpty || _name.text == _preset?.label) _name.text = next?.label ?? '';
      _preset = next;
      _base.text = next?.baseUrl ?? '';
      _model.text = next?.models.first ?? '';
      _key.clear();
      _visible = false;
      _message = null;
    });
  }

  void _addressChanged(String _) {
    setState(() {
      _preset = null;
      _message = null;
      if (_key.text.isNotEmpty) {
        _key.clear();
        _visible = false;
        _message = '地址已变更，请重新填写密钥';
        _ok = false;
      }
      _resetModels();
    });
  }

  Future<void> _run({bool test = false, bool delete = false}) async {
    if (_busy) return;
    _cancelList();
    final c = _config;
    setState(() {
      _busy = true;
      _message = null;
      _ok = false;
    });
    try {
      if (delete) {
        final active = widget.state.settings.activeAiId == _id;
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('删除此配置？'),
            content: Text('将删除本机保存的配置和密钥。${active ? '删除后只使用本地分类。' : ''}'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
              TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('删除')),
            ],
          ),
        );
        if (yes != true || !mounted) return;
      } else {
        if (!c.isComplete) throw AiException('请填写接口地址、模型名和密钥');
        if (!test && _timeoutSeconds != c.scanTimeoutSeconds) {
          throw AiException('扫描超时请填写 1 到 ${AiConfig.maxScanTimeoutSeconds} 之间的整数秒数');
        }
        c.endpointFor(c.primary);
      }
      final state = widget.state;
      if (test) {
        _message = await state.testAi(c);
        _ok = true;
      } else {
        await state.updateSettings(delete ? state.settings.removeProfile(_id) : state.settings.saveProfile(c));
        if (mounted) Navigator.pop(context);
      }
    } on AiException catch (e) {
      _message = e.message;
    } catch (_) {
      _message = test ? '连接失败，请核对接口配置' : '保存失败，请检查本机密钥库';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _scanOption(String label, int value, int max, ValueChanged<int> update) {
    return Expanded(child: InputDecorator(
      decoration: InputDecoration(labelText: label),
      child: DropdownButtonHideUnderline(child: DropdownButton<int>(
        isExpanded: true,
        isDense: true,
        menuMaxHeight: 280,
        value: value,
        items: [for (var i = 1; i <= max; i++) DropdownMenuItem(value: i, child: Text('$i'))],
        onChanged: _busy ? null : (v) {
          if (v != null) setState(() => update(v));
        },
      )),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final preset = _preset;
    final first = widget.state.settings.aiProfiles.isEmpty;
    return DirtyGuard(dirty: !_busy && _dirty, child: Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SizedBox(width: 460, child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(widget.existing == null ? '添加 AI 配置' : '编辑 AI 配置',
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
            if (widget.existing != null)
              IconButton(tooltip: '删除配置', onPressed: _busy ? null : () => _run(delete: true),
                  icon: Icon(Icons.delete_outline, color: context.colors.red)),
            const CloseButton(),
          ]),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(preset?.label ?? '选择预设或自定义接口'),
            subtitle: Text(_model.text.trim().isEmpty
                ? '选择或填写模型后自动匹配协议'
                : '${_config.primary.label} 优先，接口不支持时尝试 Chat'),
            trailing: const Icon(Icons.expand_more),
            onTap: _busy ? null : _pick,
          ),
          TextField(controller: _name, enabled: !_busy, onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: '配置名称', hintText: '留空使用模型名')),
          const SizedBox(height: 12),
          TextField(controller: _base, enabled: !_busy, onChanged: _addressChanged,
              decoration: const InputDecoration(labelText: '接口地址（Base URL）', hintText: 'https://example.com')),
          const SizedBox(height: 12),
          TextField(
            controller: _key, enabled: !_busy, obscureText: !_visible,
            autocorrect: false, enableSuggestions: false,
            onChanged: (_) => setState(() {
              _message = null;
              _resetModels();
            }),
            decoration: InputDecoration(
              labelText: 'API Key',
              suffixIcon: IconButton(onPressed: () => setState(() => _visible = !_visible),
                  icon: Icon(_visible ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 18)),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _model, enabled: !_busy,
            onChanged: (_) => setState(() {
              _autoFilled = false;
              _message = null;
            }),
            decoration: InputDecoration(
              labelText: '模型名',
              hintText: '选择或手动输入',
              suffixIcon: Row(mainAxisSize: MainAxisSize.min, children: [
                if (_listing != null)
                  const Padding(padding: EdgeInsets.all(12),
                      child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                else
                  IconButton(tooltip: '刷新模型列表', icon: const Icon(Icons.refresh),
                      onPressed: _busy || _base.text.trim().isEmpty ? null : _fetchModels),
                IconButton(tooltip: '选择模型', icon: const Icon(Icons.expand_more),
                    onPressed: _busy || _listing != null || (_models.isEmpty && _base.text.trim().isEmpty)
                        ? null : _chooseModel),
              ]),
            ),
          ),
          if (_listing == null && (_listHint != null || _models.isNotEmpty))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _listHint != null
                    ? '$_listHint${_models.isEmpty ? '，可手动填写' : '，可从已有列表选择或手填'}'
                    : _remoteModels == null ? '内置 ${_models.length} 个模型，填写密钥后自动获取'
                    : '已获取 ${_models.length} 个模型${_autoFilled ? '，已自动填入' : '，点击右侧箭头选择'}',
                style: context.caption,
              ),
            ),
          const SizedBox(height: 12),
          Row(children: [
            _scanOption('扫描并发数', _concurrency, AiConfig.maxConcurrency, (v) => _concurrency = v),
            const SizedBox(width: 8),
            _scanOption('每批备注数', _batchSize, AiConfig.maxBatchSize, (v) => _batchSize = v),
            const SizedBox(width: 8),
            Expanded(child: TextField(
              controller: _timeout,
              enabled: !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '超时（秒）'),
              onChanged: (_) => setState(() => _message = null),
            )),
          ]),
          const SizedBox(height: 6),
          Text('仅影响全量扫描。请求超时可设 1–${AiConfig.maxScanTimeoutSeconds} 秒，限流时自动降速。每批设为 1 可逐条识别。',
              style: context.caption),
          const SizedBox(height: 10),
          Text('密钥只存本机系统密钥库。测试使用「奶茶」及分类名。记账时会发送消费描述和分类名，请避免在备注中填写敏感信息。',
              style: context.caption),
          if (_message != null) Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_message!, style: TextStyle(color: _ok ? context.colors.accent : context.colors.red)),
          ),
          const SizedBox(height: 14),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _busy ? null : () => _run(test: true), child: const Text('测试连接'))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton(onPressed: _busy ? null : () => _run(), child: Text(first ? '保存并启用' : '保存'))),
          ]),
        ]),
      )),
    ));
  }
}

class _ModelPicker extends StatefulWidget {
  const _ModelPicker({required this.models, required this.current});
  final List<String> models;
  final String current;

  @override
  State<_ModelPicker> createState() => _ModelPickerState();
}

class _ModelPickerState extends State<_ModelPicker> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final matches = widget.models.where((m) => m.toLowerCase().contains(_filter)).toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SizedBox(width: 460, height: 480, child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 4, 4),
          child: Row(children: [
            Expanded(child: TextField(
              autofocus: widget.models.length > 10,
              decoration: const InputDecoration(hintText: '搜索模型', prefixIcon: Icon(Icons.search)),
              onChanged: (value) => setState(() => _filter = value.trim().toLowerCase()),
            )),
            const CloseButton(),
          ]),
        ),
        Expanded(child: matches.isEmpty ? const Center(child: Text('没有匹配的模型')) : ListView.builder(
          itemCount: matches.length,
          itemBuilder: (context, i) => ListTile(
            title: Text(matches[i]),
            selected: matches[i] == widget.current,
            trailing: matches[i] == widget.current ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(context, matches[i]),
          ),
        )),
      ])),
    );
  }
}

class _PresetPicker extends StatefulWidget {
  const _PresetPicker();

  @override
  State<_PresetPicker> createState() => _PresetPickerState();
}

class _PresetPickerState extends State<_PresetPicker> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final matches = aiPresets.where((p) =>
        '${p.label} ${p.id} ${p.baseUrl} ${p.models.join(' ')}'.toLowerCase().contains(_filter)).toList();
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: SizedBox(width: 460, height: 510, child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 4),
          child: TextField(
            autofocus: true,
            decoration: const InputDecoration(hintText: '搜索厂商、套餐或模型', prefixIcon: Icon(Icons.search)),
            onChanged: (value) => setState(() => _filter = value.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: matches.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return ListTile(title: const Text('自定义接口'), leading: const Icon(Icons.tune),
                    onTap: () => Navigator.pop(context, ''));
              }
              final p = matches[i - 1];
              return ListTile(
                title: Text(p.label),
                subtitle: Text(Uri.parse(p.baseUrl).host),
                onTap: () => Navigator.pop(context, p.id),
              );
            },
          ),
        ),
      ])),
    );
  }
}
