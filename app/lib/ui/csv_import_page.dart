import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../core/money.dart';
import '../services/csv_import_service.dart';
import '../state/app_state.dart';
import 'theme.dart';

class CsvImportPage extends StatefulWidget {
  const CsvImportPage({super.key, required this.state});
  final AppState state;

  @override
  State<CsvImportPage> createState() => _CsvImportPageState();
}

class _CsvImportPageState extends State<CsvImportPage> {
  late final _service = CsvImportService(widget.state);
  bool _busy = false;
  CsvBatch? _latest;
  CsvSource? _source;
  String _name = '';
  Map<CsvColumn, int> _mapping = {};
  bool _confirmed = false;
  CsvPreview? _preview;

  @override
  void initState() {
    super.initState();
    _run(() async => _latest = await _service.latest());
  }

  Future<void> _run(Future<void> Function() task) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await task();
    } on FormatException catch (error) {
      if (mounted) showSnack(context, error.message);
    } catch (_) {
      if (mounted) showSnack(context, '操作失败，请检查文件和本机可用空间后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(
      dialogTitle: '选择账单 CSV',
      type: FileType.custom,
      allowedExtensions: ['csv'],
    );
    if (file == null || !mounted) return;
    final source = CsvSource.parse(await file.readAsBytes());
    _source = source;
    _name = file.name;
    _mapping = source.mapping;
    _confirmed = false;
    _preview = null;
    if (source.isBeeCount) await _load();
  }

  Future<void> _load() async {
    _preview = await _service.preview(_source!, mapping: _mapping, confirmedCnyExpenses: _confirmed);
  }

  Future<bool> _confirm(String title, String content, String action) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(action)),
        ],
      ),
    );
    return mounted && result == true;
  }

  Future<void> _append() async {
    final preview = _preview!;
    final count = preview.selected.length;
    final duplicates = preview.selected.where((e) => e.duplicate != CsvDuplicate.none).length;
    final confirmed = await _confirm(
      '追加 $count 笔支出？',
      '合计 ¥${formatYuan(preview.total)}。'
          '${duplicates > 0 ? '其中 $duplicates 笔疑似重复。' : ''}\n\n'
          '导入前会在本机备份当前账本。仅保留最近一次导入前的备份和撤销记录。',
      '确认导入',
    );
    if (!confirmed) return;
    final added = await _service.append(preview);
    _source = null;
    _preview = null;
    _latest = await _service.latest();
    if (mounted) showSnack(context, '已新增 $added 笔支出');
  }

  Future<void> _undo() async {
    final last = _latest!;
    final confirmed = await _confirm(
      '撤销最近一次导入？',
      '将删除 ${last.removable} 笔未改动的导入记录。已编辑的 ${last.modified} 笔会保留。',
      '撤销导入',
    );
    if (!confirmed) return;
    final deleted = await _service.undo(last);
    _latest = await _service.latest();
    if (mounted) showSnack(context, '已撤销 $deleted 笔导入记录');
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    final preview = _preview;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('导入账单')),
        body: SafeArea(
          child: Narrow(
            child: IgnorePointer(
              ignoring: _busy,
              child: Column(
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  Expanded(
                    child: ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: 1 + (preview?.entries.length ?? 0) + (preview?.skipped.length ?? 0),
                      itemBuilder: (context, i) {
                        if (i == 0) return _header(source, preview);
                        final index = i - 1;
                        if (index < preview!.entries.length) return _entry(preview, preview.entries[index]);
                        final skipped = preview.skipped[index - preview.entries.length];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.block, color: FinnyColors.ink3, size: 18),
                          title: Text('第 ${skipped.row} 行 · ${skipped.reason}'),
                        );
                      },
                    ),
                  ),
                  if (preview != null && preview.entries.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                      child: SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _busy || preview.selected.isEmpty ? null : () => _run(_append),
                          child: Text('导入 ${preview.selected.length} 笔 · ¥${formatYuan(preview.total)}'),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(CsvSource? source, CsvPreview? preview) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FCard(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: ListTile(
          leading: const Icon(Icons.file_upload_outlined),
          title: Text(source == null ? '选择 CSV 文件' : _name, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: source == null ? null : Text(source.isBeeCount ? 'BeeCount · 更换文件' : '通用 CSV · 更换文件'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _run(_pick),
        ),
      ),
      if (source == null) ...[
        const Text(
          '支持 BeeCount 导出的账单和带表头的 UTF-8 CSV。只导入人民币支出，不读取附件，不调用 AI。\n\n'
          '日期示例 2026-12-19 12:30。金额须为正数，最多两位小数。导入前可核对每笔记录和分类。',
          style: TextStyle(color: FinnyColors.ink2, height: 1.6),
        ),
        if (_latest != null && _latest!.removable > 0)
          TextButton(onPressed: () => _run(_undo), child: Text('撤销最近一次导入（${_latest!.removable} 笔）')),
      ] else if (preview == null) ...[
        FCard(
          child: Column(
            children: [
              for (final field in CsvColumn.values)
                _dropdown(
                  field.label,
                  _mapping[field] ?? -1,
                  {-1: '未指定', for (final (i, header) in source.headers.indexed) i: '${i + 1} · $header'},
                  (field == CsvColumn.type || field == CsvColumn.currency) &&
                          source.mapping.containsKey(field)
                      ? null
                      : (id) => setState(() {
                          _confirmed = false;
                          if (id < 0) {
                            _mapping.remove(field);
                          } else {
                            _mapping[field] = id;
                          }
                        }),
                ),
              if (!_mapping.containsKey(CsvColumn.currency) || !_mapping.containsKey(CsvColumn.type))
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _confirmed,
                  title: const Text('我确认文件仅包含人民币支出'),
                  onChanged: (v) => setState(() => _confirmed = v == true),
                ),
            ],
          ),
        ),
        FilledButton(onPressed: () => _run(_load), child: const Text('预览账单')),
      ] else ...[
        if (preview.categories.isNotEmpty)
          FCard(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ExpansionTile(
              title: const Text('分类对应'),
              subtitle: const Text('优先匹配二级分类，未匹配的归入「其他」'),
              children: [
                for (final entry in preview.categories.entries)
                  _dropdown(entry.key.isEmpty ? '无分类' : entry.key, entry.value, {
                    for (final c in widget.state.categories) c.id: c.name,
                  }, (id) => setState(() => preview.categories[entry.key] = id)),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(child: Text('可选 ${preview.entries.length} 笔 · 跳过 ${preview.skipped.length} 笔')),
            if (!source.isBeeCount)
              TextButton(onPressed: () => setState(() => _preview = null), child: const Text('调整列')),
          ],
        ),
        if (preview.skipped.isNotEmpty)
          Text(
            preview.skipCounts.entries.map((e) => '${e.key} ${e.value} 笔').join(' · '),
            style: const TextStyle(fontSize: 13, color: FinnyColors.ink2),
          ),
        if (preview.entries.any((e) => e.duplicate != CsvDuplicate.none))
          const Text(
            '同一分钟、金额和备注相同的记录可能重复。账本已有的默认不选，文件内重复的默认保留。',
            style: TextStyle(fontSize: 13, color: FinnyColors.orangeText),
          ),
      ],
    ],
  );

  Widget _dropdown(String label, int id, Map<int, String> options, ValueChanged<int>? changed) => Row(
    children: [
      Expanded(child: Text(label)),
      Expanded(
        flex: 2,
        child: DropdownButton<int>(
          isExpanded: true,
          value: id,
          items: [
            for (final option in options.entries)
              DropdownMenuItem(
                value: option.key,
                child: Text(option.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: changed == null
              ? null
              : (value) {
                  if (value != null) changed(value);
                },
        ),
      ),
    ],
  );

  Widget _entry(CsvPreview preview, CsvEntry item) {
    final category = widget.state.categoryById(preview.categories[item.sourceCategory]!);
    final time = item.time.toIso8601String().substring(0, 19).replaceFirst('T', ' ');
    final warning = switch (item.duplicate) {
      CsvDuplicate.inLedger => ' · 账本内疑似重复',
      CsvDuplicate.inFile => ' · 文件内疑似重复',
      CsvDuplicate.none => '',
    };
    return CheckboxListTile(
      value: item.selected,
      onChanged: (checked) => setState(() => item.selected = checked == true),
      title: Text('¥${formatYuan(item.cents)}  ${item.note.isEmpty ? category.name : item.note}'),
      subtitle: Text('第 ${item.row} 行 · ${category.name}$warning\n$time'),
    );
  }
}
