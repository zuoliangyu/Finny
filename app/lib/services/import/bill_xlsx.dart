import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

/// 只读取指定的账单工作表，忽略说明页与转账页，不将源文件解压到磁盘。
class BillSheet {
  static const headers = ['时间', '类型', '金额', '一级分类', '二级分类', '备注'];
  static const _finnyHeaders = ['日期时间', '金额（元）', '分类', '备注'];
  static const _kapiHeaders = [
    '日期', '时间', '类型', '金额', '一级分类', '二级分类', '标签',
    '账户', '计入收支', '计入预算', '所属账本', '备注', '分摊明细',
  ];
  static const _invalid = FormatException('无法读取账单，请使用未加密的 XLSX 并填写数值，不要填写公式');
  static const _wrongSheet = FormatException('请选择 Finny 模板或咔皮账单，请保留原表名和表头');
  static const _empty = FormatException('没有可预览的账单，请在明细页从第 2 行开始填写支出');
  static final _ref = RegExp(r'^([A-Z])([1-9]\d*)$');

  BillSheet._(this.isFinny);
  final bool isFinny;
  final rows = <List<String>>[];
  final lineNumbers = <int>[];
  final excluded = <int, String>{};

  static BillSheet parse(List<int> bytes) {
    try {
      final zip = ZipDecoder().decodeBytes(bytes, throwOnError: true);
      XmlDocument read(String path) {
        final entry = zip.find(path);
        if (entry == null || !entry.isFile || entry.size > 16 * 1024 * 1024) throw _invalid;
        final text = utf8.decode(entry.content);
        if (text.contains('<!DOCTYPE')) throw _invalid;
        return XmlDocument.parse(text);
      }

      final workbook = read('xl/workbook.xml');
      final sheet = workbook.findAllElements('sheet', namespaceUri: '*')
          .where((s) => const {'Finny 支出', '收支账单'}.contains(s.getAttribute('name'))).singleOrNull;
      if (sheet == null) throw _wrongSheet;
      final result = BillSheet._(sheet.getAttribute('name') == 'Finny 支出');
      final expected = result.isFinny ? _finnyHeaders : _kapiHeaders;
      final date1904 = workbook.findAllElements('workbookPr', namespaceUri: '*')
          .firstOrNull?.getAttribute('date1904');
      final id = sheet.getAttribute('id', namespaceUri: '*');
      if (id == null) throw _invalid;
      final link = read('xl/_rels/workbook.xml.rels').findAllElements('Relationship', namespaceUri: '*')
          .where((r) => r.getAttribute('Id') == id).single;
      final target = link.getAttribute('Target')!;
      final path = target.startsWith('/') ? target.substring(1) : 'xl/$target';
      if (link.getAttribute('TargetMode') == 'External' ||
          !RegExp(r'^xl/worksheets/[^/\\]+\.xml$').hasMatch(path)) {
        throw _invalid;
      }

      // 导出文件中的 dimension 可能只有 A1，必须以实际单元格坐标为准。
      final strings = zip.find('xl/sharedStrings.xml') == null
          ? <String>[]
          : read('xl/sharedStrings.xml').findAllElements('si', namespaceUri: '*').map(_text).toList();
      var previous = 0;
      for (final row in read(path).findAllElements('row', namespaceUri: '*')) {
        final line = int.parse(row.getAttribute('r')!);
        if (previous == 0 && line != 1) throw _wrongSheet;
        if (line <= previous) throw _invalid;
        previous = line;
        final values = List.filled(expected.length, '');
        for (final cell in row.findElements('c', namespaceUri: '*')) {
          final ref = _ref.firstMatch(cell.getAttribute('r')!);
          if (ref == null || int.parse(ref[2]!) != line) throw _invalid;
          final column = ref[1]!.codeUnitAt(0) - 65;
          if (cell.getElement('f', namespaceUri: '*') != null) throw _invalid;
          final value = cell.getElement('v', namespaceUri: '*')?.innerText ?? '';
          final text = switch (cell.getAttribute('t')) {
            's' => strings[int.parse(value)],
            'inlineStr' => _text(cell),
            // Excel 的 ISO 日期沿用单元格显示的本地时刻，精确到秒。
            'd' => value.replaceFirst(RegExp(r'(?:\.\d+)?Z?$'), ''),
            'e' => throw _invalid,
            _ => value,
          };
          if (column >= values.length) {
            if (text.isNotEmpty) throw _wrongSheet;
            continue;
          }
          final numeric = cell.getAttribute('t') == null || cell.getAttribute('t') == 'n';
          values[column] = line == 1 || !numeric
              ? text.trim()
              : result.isFinny && column == 0
                  ? _excelTime(text.trim(), date1904 == '1' || date1904 == 'true')
                  : column == (result.isFinny ? 1 : 3) ? _excelAmount(text.trim()) : text.trim();
        }
        if (line == 1) {
          if (values.join(',') != expected.join(',')) throw _wrongSheet;
        } else if (values.any((s) => s.isNotEmpty)) {
          result._add(line, values);
        }
      }
      if (result.rows.isEmpty) throw _empty;
      return result;
    } catch (e) {
      if (identical(e, _wrongSheet) || identical(e, _empty)) rethrow;
      throw _invalid;
    }
  }

  static String _text(XmlElement cell) =>
      cell.findAllElements('t', namespaceUri: '*').map((e) => e.innerText).join();

  // Excel 会把 8.7 存成 8.6999999999999993。只还原浮点误差，真正的三位小数仍判为无效。
  static String _excelAmount(String text) {
    final value = double.tryParse(text);
    if (value == null || !value.isFinite || value.abs() >= 1e12) return text;
    final cents = value * 100;
    final rounded = cents.roundToDouble();
    return (cents - rounded).abs() < 1e-3 ? (rounded / 100).toStringAsFixed(2) : text;
  }

  // Excel 日期的小数部分是一天中的时间。按日历计算，避免时区偏移。
  static String _excelTime(String text, bool date1904) {
    final days = double.tryParse(text);
    if (days == null || !days.isFinite || days < 0 || days >= 2958466) return text;
    if (!date1904 && days < 61) return '';
    final epoch = date1904 ? DateTime.utc(1904) : DateTime.utc(1899, 12, 30);
    final time = epoch.add(Duration(seconds: (days * Duration.secondsPerDay).round()));
    return time.toIso8601String().split('.').first;
  }

  void _add(int line, List<String> values) {
    lineNumbers.add(line);
    if (isFinny) {
      rows.add([values[0], '支出', values[1], values[2], '', values[3]]);
      return;
    }
    final time = '${values[0]} ${values[1]}';
    rows.add([time, values[2], values[3], values[4], values[5], values[11]]);
    if (values[8] != '是' || values[9] != '是') {
      excluded[line] = '未同时计入收支和预算';
    } else if (values[12].isNotEmpty) {
      excluded[line] = '含分摊明细';
    } else if (values[0].isEmpty || values[1].isEmpty) {
      excluded[line] = '日期或时间缺失';
    }
  }
}
