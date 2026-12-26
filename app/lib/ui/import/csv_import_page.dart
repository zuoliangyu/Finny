import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'package:finny/core/money.dart';
import 'package:finny/services/import/csv_import_service.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/ui/search/search_page.dart';
import 'package:finny/ui/theme/panel.dart';
import 'package:finny/ui/theme/theme.dart';
import 'package:finny/ui/theme/widgets.dart';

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
  bool _onlyDuplicates = false;
  CsvPreview? _preview;

  /// 用户改过列、分类或勾选，离开前要确认。
  bool _touched = false;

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

  Future<void> _saveTemplate() async {
    final data = await rootBundle.load('assets/finny-import.xlsx');
    final file = await FilePicker.saveFile(
      dialogTitle: '保存 Excel 导入模板',
      fileName: 'Finny-账单导入模板.xlsx',
      mimeType: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
      bytes: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
    if (file != null && mounted) showSnack(context, '模板已保存，填写「Finny 支出」页后即可导入');
  }

  String _dateRange(DateTime first, DateTime last) {
    final a = first.toIso8601String().substring(0, 10);
    final b = last.toIso8601String().substring(0, 10);
    return a == b ? a : '$a 至 $b';
  }

  String _entryRange(Iterable<CsvEntry> entries) {
    var first = entries.first.time;
    var last = first;
    for (final e in entries) {
      if (e.time.isBefore(first)) first = e.time;
      if (e.time.isAfter(last)) last = e.time;
    }
    return _dateRange(first, last);
  }

  Future<void> _viewRange(CsvBatch batch) async {
    final a = batch.first, b = batch.last;
    await Navigator.push(context, MaterialPageRoute<void>(
      builder: (_) => SearchPage(
        state: widget.state,
        range: (start: DateTime(a.year, a.month, a.day), end: DateTime(b.year, b.month, b.day + 1)),
      ),
    ));
    if (mounted) await _run(() async => _latest = await _service.latest());
  }

  Future<void> _pick() async {
    final file = await FilePicker.pickFile(
      dialogTitle: '选择账单文件',
      type: FileType.custom,
      allowedExtensions: ['csv', 'xlsx'],
    );
    if (file == null || !mounted) return;
    final bytes = await file.readAsBytes();
    final source = file.name.toLowerCase().endsWith('.xlsx')
        ? await compute(CsvSource.fromXlsx, bytes)
        : CsvSource.parse(bytes);
    if (!mounted) return;
    _source = source;
    _name = file.name;
    _mapping = source.mapping;
    _confirmed = false;
    _onlyDuplicates = false;
    _touched = false;
    _preview = null;
    if (source.isBeeCount || source.isKapi || source.isFinny) await _load();
  }

  Future<void> _load() async {
    _preview = await _service.preview(_source!, mapping: _mapping, confirmedCnyExpenses: _confirmed);
  }

  Future<bool> _confirm(String title, String content, String action) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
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
    final kapi = _source!.isKapi;
    final confirmed = await _confirm(
      '追加 $count 笔支出？',
      '${_entryRange(preview.selected)}\n'
          '${kapi ? '咔皮账单没有币种列，请确认所选支出均为人民币。\n' : ''}合计 ¥${formatYuan(preview.total)}。'
          '${duplicates > 0 ? '其中 $duplicates 笔疑似重复。' : ''}\n\n'
          '导入前会在本机备份当前账本。仅保留最近一次导入前的备份和撤销记录。',
      kapi ? '按人民币导入' : '确认导入',
    );
    if (!confirmed) return;
    final added = await _service.append(preview);
    _source = null;
    _preview = null;
    _touched = false;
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
    final entries = preview?.entries ?? const <CsvEntry>[];
    final visible = _onlyDuplicates ? entries.where((e) => e.duplicate != CsvDuplicate.none).toList() : entries;
    return DirtyGuard(
      dirty: !_busy && _touched,
      title: '放弃这次导入？',
      child: PopScope<Object?>(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy) showSnack(context, '正在处理，请稍候');
      },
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
                      itemCount: 1 + visible.length + (_onlyDuplicates ? 0 : preview?.skipped.length ?? 0),
                      itemBuilder: (context, i) {
                        if (i == 0) return _header(source, preview);
                        final index = i - 1;
                        if (index < visible.length) return _entry(preview!, visible[index]);
                        final skipped = preview!.skipped[index - visible.length];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.block, size: 18),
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
      ),
    );
  }

  Widget _header(CsvSource? source, CsvPreview? preview) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      FCard(
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: const Icon(Icons.file_upload_outlined),
          title: Text(source == null ? '选择 CSV 或 XLSX 文件' : _name, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: source == null ? null : Text(source.isFinny ? 'Finny 支出模板' :
              source.isKapi ? '咔皮记账 · 收支账单' : source.isBeeCount ? 'BeeCount · 更换文件' : '通用 CSV · 更换文件'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _run(_pick),
        ),
      ),
      if (source == null) ...[
        FCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('下载 Excel 导入模板'),
            subtitle: const Text('只需填写日期和人民币金额，内附示例'),
            onTap: () => _run(_saveTemplate),
          ),
        ),
        if (_latest case final last?)
          FCard(
            padding: EdgeInsets.zero,
            child: ListTile(
              title: Text('最近导入 ${last.removable + last.modified} 笔'),
              subtitle: Text(_dateRange(last.first, last.last)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _viewRange(last),
            ),
          ),
        Text('支持 Finny 模板、咔皮记账原始 XLSX、BeeCount 和通用 UTF-8 CSV。仅导入人民币支出，不调用 AI。',
            style: context.caption),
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
                          _touched = true;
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
        if (preview.entries.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('支出日期  ${_entryRange(preview.entries)}',
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        if (source.isKapi)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('仅预览「收支账单」中的正额支出，按人民币计算。请核对币种、分类和疑似重复项。',
                style: context.caption),
          ),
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
                  }, (id) => setState(() {
                    _touched = true;
                    preview.selectCategory(entry.key, id);
                  })),
              ],
            ),
          ),
        Row(
          children: [
            Expanded(child: Text('可选 ${preview.entries.length} 笔 · 跳过 ${preview.skipped.length} 笔')),
            if (!source.isBeeCount && !source.isKapi && !source.isFinny)
              TextButton(onPressed: () => setState(() {
                _preview = null;
                _onlyDuplicates = false;
              }), child: const Text('调整列')),
          ],
        ),
        if (preview.skipped.isNotEmpty)
          Text(
            preview.skipCounts.entries.map((e) => '${e.key} ${e.value} 笔').join(' · '),
            style: context.caption,
          ),
        if (preview.entries.any((e) => e.duplicate != CsvDuplicate.none)) ...[
          Text(
            '同一分钟、金额和备注相同，或与订阅扣款同日同金额的记录可能重复。账本已有的默认不选，文件内重复的默认保留。',
            style: context.caption.copyWith(color: context.colors.orangeText),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _onlyDuplicates,
            title: const Text('仅看疑似重复项'),
            subtitle: const Text('只筛选显示，底部合计仍包含全部已勾选记录'),
            onChanged: (v) => setState(() => _onlyDuplicates = v == true),
          ),
        ],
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
      CsvDuplicate.subscription => ' · 可能是已入账的订阅',
      CsvDuplicate.inFile => ' · 文件内疑似重复',
      CsvDuplicate.none => '',
    };
    return CheckboxListTile(
      value: item.selected,
      onChanged: (checked) => setState(() {
        _touched = true;
        item.selected = checked == true;
      }),
      title: Text('¥${formatYuan(item.cents)}  ${item.note.isEmpty ? category.name : item.note}'),
      subtitle: Text('第 ${item.row} 行 · ${category.name}$warning\n$time'),
    );
  }
}
