import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseExecutor;

import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/import/bill_xlsx.dart';

bool _hasUnclosedQuote(String input) {
  var inQuotes = false;
  for (var i = 0; i < input.length; i++) {
    if (input.codeUnitAt(i) != 0x22) continue;
    if (inQuotes && i + 1 < input.length && input.codeUnitAt(i + 1) == 0x22) {
      i++;
    } else {
      inQuotes = !inQuotes;
    }
  }
  return inQuotes;
}

enum CsvColumn {
  time('时间', ['时间', '交易时间', '日期', '交易日期', '日期时间', 'time', 'date', 'datetime']),
  amount('金额', ['金额', '金额(元)', '金额（元）', '支出金额', 'amount']),
  type('类型', ['收支', '收/支', '收支类型', '类型', 'type', '交易类型']),
  currency('币种', ['币种', '货币', '货币代码', 'currency']),
  category('分类', ['分类', '一级分类', '类别', 'category']),
  subcategory('二级分类', ['二级分类', '子分类', 'subcategory']),
  note('备注', ['备注', '描述', '摘要', 'note', 'description', 'memo']);

  const CsvColumn(this.label, this.headers);
  final String label;
  final List<String> headers;
}

class CsvSource {
  CsvSource._(this.headers, this._records, this._hash, [this._sheet]);
  final List<String> headers;
  final List<List<String>> _records;
  final String _hash;
  final BillSheet? _sheet;

  bool get isKapi => _sheet?.isFinny == false;
  bool get isFinny => _sheet?.isFinny == true;

  static CsvSource fromXlsx(List<int> bytes) {
    final sheet = BillSheet.parse(bytes);
    return CsvSource._(BillSheet.headers, sheet.rows, sha256.convert(bytes).toString(), sheet);
  }

  static CsvSource parse(List<int> bytes) {
    final List<List<String>> rows;
    try {
      // 在 CSV 解码前统一记录分隔符，由解析器处理引号内的换行及逗号。
      final content = utf8.decode(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      if (_hasUnclosedQuote(content)) {
        throw const FormatException('引号未闭合');
      }
      final parsed = Csv(
        fieldDelimiter: ',',
        autoDetect: false,
        skipEmptyLines: true,
      ).decode(content);
      rows = [for (final row in parsed) row.cast<String>()];
    } on FormatException {
      throw const FormatException('请使用 UTF-8 编码，并检查 CSV 的引号和分隔符');
    }
    if (rows.length < 2 || rows.first.length < 2) {
      throw const FormatException('请选择包含表头和明细的逗号分隔 CSV');
    }
    final headers = rows.first.map((value) => value.trim().toLowerCase()).toList();
    return CsvSource._(headers, rows.skip(1).toList(), sha256.convert(bytes).toString());
  }

  bool get isBeeCount => const [
    '类型,分类,二级分类,金额,币种,账户,转出账户,转入账户,备注,时间,标签,附件',
    'type,category,subcategory,amount,currency,account,from account,to account,note,time,tags,attachments',
  ].contains(headers.join(','));

  Map<CsvColumn, int> get mapping {
    final columns = <CsvColumn, int>{};
    for (final key in CsvColumn.values) {
      for (final name in key.headers) {
        final i = headers.indexOf(name);
        if (i >= 0) {
          columns[key] = i;
          break;
        }
      }
    }
    return columns;
  }

  void validate(Map<CsvColumn, int> columns, bool confirmedCnyExpenses) {
    if (!columns.containsKey(CsvColumn.time) || !columns.containsKey(CsvColumn.amount)) {
      throw const FormatException('请指定时间和金额列');
    }
    if (columns.values.toSet().length != columns.length ||
        columns.values.any((i) => i < 0 || i >= headers.length)) {
      throw const FormatException('请为每项选择不同的列');
    }
    for (final key in [CsvColumn.type, CsvColumn.currency]) {
      final known = mapping[key];
      if (known != null && columns[key] != known) {
        throw FormatException('请保留文件中的${key.label}列');
      }
      if (columns[key] == null && !confirmedCnyExpenses && !(_sheet != null && key == CsvColumn.currency)) {
        throw const FormatException('缺少类型或币种列，请确认文件仅含人民币支出');
      }
    }
  }
}

enum CsvDuplicate { none, inLedger, subscription, inFile }

class CsvEntry {
  CsvEntry(this.row, this.syncId, this.time, this.cents, this.note, this.sourceCategory, this.duplicate)
    : selected = duplicate == CsvDuplicate.none || duplicate == CsvDuplicate.inFile;

  final int row;
  final String syncId;
  final DateTime time;
  final int cents;
  final String note;
  final String sourceCategory;
  final CsvDuplicate duplicate;
  bool selected;
}

class CsvPreview {
  CsvPreview._(this._prefix);

  final String _prefix;
  final entries = <CsvEntry>[];
  final skipped = <({int row, String reason})>[];
  final skipCounts = <String, int>{};
  final categories = <String, int>{};
  final _confirmed = <String>{};
  void selectCategory(String name, int id) {
    categories[name] = id;
    _confirmed.add(name);
  }
  Iterable<CsvEntry> get selected => entries.where((e) => e.selected);
  int get total => selected.fold(0, (sum, item) => sum + item.cents);
}

typedef CsvBatch = ({String id, int removable, int modified, DateTime first, DateTime last});

class CsvImportService {
  CsvImportService(this.state, {BackupService? backup}) : _backup = backup ?? BackupService(state);

  final AppState state;
  final BackupService _backup;

  static const _kapiCategories = {
    '休闲娱乐': '娱乐', '医疗健康': '医疗', '住房': '居住', '学习办公': '学习', '其他支出': '其他',
  };

  static final _date = RegExp(r'^(\d{4})([-/])(\d{1,2})\2(\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$');
  static final _amount = RegExp(r'^[¥￥]?(?:\d{1,12}|\d{1,3}(?:,\d{3}){1,3})(?:\.\d{1,2})?$');

  static DateTime? _readDate(String text) {
    final m = _date.firstMatch(text);
    if (m == null) return null;
    int part(int i) => int.parse(m[i] ?? '0');
    final y = part(1), month = part(3), d = part(4), h = part(5), min = part(6), s = part(7);
    final date = DateTime(y, month, d, h, min, s);
    if (y == 0 ||
        date.year != y ||
        date.month != month ||
        date.day != d ||
        date.hour != h ||
        date.minute != min ||
        date.second != s) {
      return null;
    }
    return date;
  }

  static int? _readAmount(String text) {
    if (!_amount.hasMatch(text)) return null;
    final parts = text.replaceAll(RegExp(r'[¥￥,]'), '').split('.');
    return int.parse(parts.first) * 100 + (parts.length == 1 ? 0 : int.parse(parts.last.padRight(2, '0')));
  }

  Future<CsvPreview> preview(
    CsvSource source, {
    Map<CsvColumn, int>? mapping,
    bool confirmedCnyExpenses = false,
  }) async {
    final columns = mapping ?? source.mapping;
    source.validate(columns, confirmedCnyExpenses);
    final prefix = source.isFinny ? 'finny' : source.isKapi ? 'kapi' : 'csv';
    final preview = CsvPreview._('$prefix:${source._hash}:');
    final byName = {for (final c in state.categories) c.name: c.id};
    final fallback = state.categories.firstWhere((c) => c.isFallback).id;
    final ids = <String>{};
    final ledger = <(int, int, String), int>{};
    final seen = <(int, int, String)>{};
    (int, int, String) key(int ms, int amount, String note) =>
        (ms ~/ 60000, amount, note.replaceAll(RegExp(r'\s+'), '').toLowerCase());
    final rows = await state.repo.db.query(
      'transactions',
      columns: ['sync_id', 'occurred_at', 'amount', 'note', 'origin'],
    );
    // 订阅按应扣日零点入账，备注是订阅名，只能按同一天、同金额比对。
    final charges = <(int, int), int>{};
    for (final r in rows) {
      final id = r['sync_id'] as String;
      if (id.startsWith(preview._prefix)) {
        ids.add(id);
      } else if (r['origin'] == EntryOrigin.subscription.name) {
        final k = (dayKey(DateTime.fromMillisecondsSinceEpoch(r['occurred_at'] as int)), r['amount'] as int);
        charges[k] = (charges[k] ?? 0) + 1;
      } else {
        final k = key(r['occurred_at'] as int, r['amount'] as int, r['note'] as String);
        ledger[k] = (ledger[k] ?? 0) + 1;
      }
    }
    for (final (index, row) in source._records.indexed) {
      // 文件序号从表头 1 开始，以 CSV 记录为单位，换行备注不会改变行号。
      final line = source._sheet?.lineNumbers[index] ?? index + 2;
      final syncId = '${preview._prefix}$line';
      void skip(String reason) {
        preview.skipped.add((row: line, reason: reason));
        preview.skipCounts[reason] = (preview.skipCounts[reason] ?? 0) + 1;
      }

      if (row.length != source.headers.length) {
        skip('列数与表头不一致');
        continue;
      }
      if (ids.contains(syncId)) {
        skip('同一文件的该行已导入');
        continue;
      }
      final excluded = source._sheet?.excluded[line];
      if (excluded != null) {
        skip(excluded);
        continue;
      }
      String read(CsvColumn field) => columns[field] == null ? '' : row[columns[field]!].trim();
      final type = read(CsvColumn.type).toLowerCase();
      if (columns.containsKey(CsvColumn.type) && !const {'支出', '消费', 'expense'}.contains(type)) {
        skip(switch (type) {
          '收入' || 'income' => '收入',
          '转账' || 'transfer' => '转账',
          _ => '无法确认是支出',
        });
        continue;
      }
      if (columns.containsKey(CsvColumn.currency) &&
          !const {'CNY', 'RMB', '人民币'}.contains(read(CsvColumn.currency).toUpperCase())) {
        skip('非人民币或币种不明');
        continue;
      }
      final amount = _readAmount(read(CsvColumn.amount));
      if (amount == null || amount <= 0) {
        skip(amount == 0 ? '零元支出' : '金额无效');
        continue;
      }
      final time = _readDate(read(CsvColumn.time));
      if (time == null) {
        skip('日期或时间无效');
        continue;
      }
      final parent = read(CsvColumn.category);
      final sub = read(CsvColumn.subcategory);
      final sourceName = [parent, sub].where((s) => s.isNotEmpty).join(' / ');
      final mapped = source.isKapi ? byName[_kapiCategories[parent]] : null;
      preview.categories[sourceName] = byName[sub] ?? byName[parent] ?? mapped ?? fallback;
      final note = read(CsvColumn.note);
      final k = key(time.millisecondsSinceEpoch, amount, note);
      final first = seen.add(k);
      var duplicate = first ? CsvDuplicate.none : CsvDuplicate.inFile;
      final charge = (dayKey(time), amount);
      if ((ledger[k] ?? 0) > 0) {
        ledger[k] = ledger[k]! - 1;
        duplicate = CsvDuplicate.inLedger;
      } else if ((charges[charge] ?? 0) > 0) {
        charges[charge] = charges[charge]! - 1;
        duplicate = CsvDuplicate.subscription;
      }
      preview.entries.add(CsvEntry(line, syncId, time, amount, note, sourceName, duplicate));
    }
    return preview;
  }

  Future<int> append(CsvPreview preview) async {
    final selected = preview.selected.toList();
    if (selected.isEmpty) return 0;
    Future<List<CsvEntry>> missing(DatabaseExecutor db) async {
      final known = await db.query(
        'transactions',
        columns: ['sync_id'],
        where: 'sync_id LIKE ?',
        whereArgs: ['${preview._prefix}%'],
      );
      final ids = known.map((r) => r['sync_id']).toSet();
      return selected.where((e) => ids.add(e.syncId)).toList();
    }

    // 重复提交同一份预览时不要覆盖真正导入前的备份。
    if ((await missing(state.repo.db)).isEmpty) return 0;
    await _backup.saveBeforeImport();
    final inserted = await state.repo.db.transaction((txn) async {
      // 用户查看预览期间可能已同步同一文件，事务内重新检查。
      final fresh = await missing(txn);
      if (fresh.isEmpty) return 0;
      final now = state.clock();
      final batchId = DateTime.now().microsecondsSinceEpoch.toString();
      final batch = txn.batch();
      batch.update('transactions', {'import_batch': ''}, where: "import_batch <> ''");
      for (final e in fresh) {
        batch.insert('transactions', {
          'amount': e.cents,
          'note': e.note,
          'category_id': preview.categories[e.sourceCategory]!,
          'occurred_at': e.time.millisecondsSinceEpoch,
          'created_at': now.millisecondsSinceEpoch,
          'origin': EntryOrigin.imported.name,
          'class_source': (preview._confirmed.contains(e.sourceCategory)
              ? ClassSource.confirmed : ClassSource.manual).name,
          'sync_id': e.syncId,
          'import_batch': batchId,
        });
      }
      await batch.commit(noResult: true);
      return fresh.length;
    });
    if (inserted > 0) await state.reload();
    return inserted;
  }

  Future<CsvBatch?> latest() async {
    final rows = await state.repo.db.rawQuery('''
      SELECT import_batch, COUNT(*) AS n, SUM(import_modified) AS modified,
             MIN(occurred_at) AS first_time, MAX(occurred_at) AS last_time
      FROM transactions WHERE import_batch <> '' AND origin = 'imported'
      GROUP BY import_batch ORDER BY import_batch DESC LIMIT 1
    ''');
    if (rows.isEmpty) return null;
    final row = rows.single;
    final modified = row['modified'] as int;
    return (
      id: row['import_batch'] as String,
      removable: (row['n'] as int) - modified,
      modified: modified,
      first: DateTime.fromMillisecondsSinceEpoch(row['first_time'] as int),
      last: DateTime.fromMillisecondsSinceEpoch(row['last_time'] as int),
    );
  }

  Future<int> undo(CsvBatch latest) async {
    final count = await state.repo.db.delete(
      'transactions',
      where: "import_batch = ? AND import_modified = 0 AND origin = 'imported'",
      whereArgs: [latest.id],
    );
    if (count > 0) await state.reload();
    return count;
  }
}
