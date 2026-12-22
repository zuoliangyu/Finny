@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/import/csv_import_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _header = '类型,分类,二级分类,金额,币种,账户,转出账户,转入账户,备注,时间,标签,附件';
const _generic = '时间,类型,金额,币种,备注,分类\n';

CsvSource _file(String content) => CsvSource.parse(utf8.encode(content));

// 模拟原始导出中的共享字符串、稀疏列和错误的 A1 范围，不依赖用户账单。
List<int> _kapi({String sheet = '收支账单', String first = '12.30'}) {
  final headers = '日期,时间,类型,金额,一级分类,二级分类,标签,账户,计入收支,计入预算,所属账本,备注,分摊明细'.split(',');
  final header = [
    for (final (i, value) in headers.indexed)
      '<c r="${String.fromCharCode(65 + i)}1" t="inlineStr"><is><t>$value</t></is></c>',
  ].join();
  String row(int n, {String type = '支出', String amount = '12.30', String budget = '是', String split = ''}) =>
      '<row r="$n"><c r="A$n" t="s"><v>0</v></c><c r="B$n" t="s"><v>1</v></c>'
      '<c r="C$n" t="inlineStr"><is><t>$type</t></is></c><c r="D$n"><v>$amount</v></c>'
      '<c r="E$n" t="s"><v>2</v></c><c r="I$n" t="s"><v>3</v></c>'
      '<c r="J$n" t="inlineStr"><is><t>$budget</t></is></c><c r="L$n" t="s"><v>4</v></c>'
      '<c r="M$n" t="inlineStr"><is><t>$split</t></is></c></row>';
  final zip = Archive()
    ..add(ArchiveFile.string('xl/workbook.xml',
        '<workbook xmlns:r="urn:rel"><sheets><sheet name="内部转账" r:id="rId1"/>'
        '<sheet name="$sheet" r:id="rId4"/></sheets></workbook>'))
    ..add(ArchiveFile.string('xl/_rels/workbook.xml.rels',
        '<Relationships><Relationship Id="rId4" Target="/xl/worksheets/sheet2.xml"/></Relationships>'))
    ..add(ArchiveFile.string('xl/sharedStrings.xml',
        '<sst><si><t>2026-06-02</t></si><si><t>08:05:48</t></si><si><t>休闲娱乐</t></si>'
        '<si><t>是</t></si><si><t>示例 &amp; 备注</t></si></sst>'))
    ..add(ArchiveFile.string('xl/worksheets/sheet2.xml',
        '<worksheet><dimension ref="A1"/><sheetData><row r="1">$header</row>'
        '${row(2, amount: first)}${row(4)}${row(5, type: '收入')}${row(6, amount: '0')}'
        '${row(7, budget: '否')}${row(8, split: '分摊')}</sheetData></worksheet>'));
  return ZipEncoder().encodeBytes(zip);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  late Database db;
  late AppState state;
  late Directory dir;
  late BackupService backup;
  late CsvImportService service;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('finny-csv-');
    db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
    state = AppState(
      repo: Repository(db),
      settingsStore: MemorySettingsStore(),
      clock: () => DateTime(2026, 12, 22),
      aiCall: (_, _, _) async => fail('导入不应请求 AI'),
    );
    await state.init();
    backup = BackupService(state, previous: File('${dir.path}/previous.json'));
    service = CsvImportService(state, backup: backup);
  });

  tearDown(() async {
    state.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });

  test('内置模板不导入说明页示例，空表提示从第二行填写', () async {
    final data = await rootBundle.load('assets/finny-import.xlsx');
    expect(
      () => CsvSource.fromXlsx(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes)),
      throwsA(isA<FormatException>().having((e) => e.message, '提示', contains('第 2 行'))),
    );
  });

  test('Finny 模板识别 Excel 日期与文本日期，最近导入按消费日显示范围', () async {
    final book = Archive()
      ..add(ArchiveFile.string('xl/workbook.xml',
          '<workbook xmlns:r="urn:rel"><sheets><sheet name="Finny 支出" r:id="r1"/></sheets></workbook>'))
      ..add(ArchiveFile.string('xl/_rels/workbook.xml.rels',
          '<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>'))
      ..add(ArchiveFile.string('xl/worksheets/sheet1.xml',
          '<worksheet><sheetData><row r="1"><c r="A1" t="str"><v>日期时间</v></c>'
          '<c r="B1" t="str"><v>金额（元）</v></c><c r="C1" t="str"><v>分类</v></c>'
          '<c r="D1" t="str"><v>备注</v></c></row>'
          '<row r="2"><c r="A2"><v>46023.5</v></c><c r="B2"><v>10.50</v></c></row>'
          '<row r="3"><c r="A3" t="str"><v>2025-12-18</v></c><c r="B3"><v>3</v></c>'
          '<c r="C3" t="str"><v>交通</v></c><c r="D3" t="str"><v>公交</v></c></row>'
          '<row r="4"><c r="A4"/></row><row r="5"><c r="A5" t="d"><v>2025-12-31T23:58:00.000Z</v></c>'
          '<c r="B5"><v>1</v></c></row></sheetData></worksheet>'));
    final source = CsvSource.fromXlsx(ZipEncoder().encodeBytes(book));
    expect(source.isFinny, isTrue);
    final p = await service.preview(source);
    expect(p.total, 1450);
    expect(p.skipped, isEmpty);
    expect(p.entries[1].note, '公交');
    expect(p.entries.last.time, DateTime(2025, 12, 31, 23, 58));
    expect(await service.append(p), 3);
    final batch = (await service.latest())!;
    expect(batch.first, DateTime(2025, 12, 18));
    expect(batch.last, DateTime(2026, 1, 1, 12));
    expect((await service.preview(source)).entries, isEmpty);
  });

  test('咔皮 XLSX 合并日期时间、保留行号、筛选支出，确认前不写库', () async {
    final source = CsvSource.fromXlsx(_kapi());
    final preview = await service.preview(source);
    expect(source.isKapi, isTrue);
    expect(preview.entries.map((e) => e.row), [2, 4]);
    expect(preview.entries.first.time, DateTime(2026, 6, 2, 8, 5, 48));
    expect(preview.entries.first.note, '示例 & 备注');
    expect(preview.entries.last.duplicate, CsvDuplicate.inFile);
    expect(preview.total, 2460);
    expect(preview.skipped.map((e) => e.row), [5, 6, 7, 8]);
    expect(state.categoryById(preview.categories['休闲娱乐']!).name, '娱乐');
    expect(await db.query('transactions'), isEmpty);
    preview.entries.last.selected = false;
    expect(await service.append(preview), 1);
    expect((await db.query('transactions')).single['amount'], 1230);
    expect((await service.preview(source)).entries.single.row, 4);
    expect(await service.append(preview), 0);
    expect(await service.undo((await service.latest())!), 1);
  });

  test('还原 Excel 的浮点误差，真正的三位小数仍判为无效', () async {
    for (final (raw, cents) in [('8.6999999999999993', 870), ('1.1000000000000001', 110), ('35', 3500), ('8.705', null)]) {
      final source = CsvSource.fromXlsx(_kapi(first: raw));
      final preview = await service.preview(source, mapping: source.mapping);
      expect(preview.entries.where((e) => e.row == 2).map((e) => e.cents).firstOrNull, cents, reason: raw);
    }
  });

  test('不将其他 XLSX 或损坏文件当作咔皮账单', () {
    expect(() => CsvSource.fromXlsx(_kapi(sheet: '其他表')), throwsFormatException);
    expect(() => CsvSource.fromXlsx([1, 2, 3]), throwsFormatException);
  });

  test('BeeCount 的 BOM、12 列、引号内换行、前后空格与二级分类', () async {
    final source = _file(
      '\uFEFF$_header\r\n'
      '支出,日用,餐饮,23.50,CNY,微信,,,"火锅, ""双人""\r\n套餐",  2026-12-10 12:15:09  ,"A,B",\r\n'
      '支出,餐饮,面食,8.00,CNY,现金,,,拉面,  2026-12-11 12:15:00  ,,\r\n'
      '收入,工资,,1.00,CNY,现金,,,,2026-12-11,,\r\n'
      '转账,,,2.00,CNY,,余额,现金,,2026-12-11,,\r\n',
    );
    expect(source.isBeeCount, isTrue);
    final preview = await service.preview(source);
    expect(preview.total, 3150);
    expect(preview.entries.first.note, '火锅, "双人"\n套餐');
    expect(preview.entries.first.time, DateTime(2026, 12, 10, 12, 15, 9));
    expect(preview.entries.last.syncId, matches(RegExp(r'^csv:[0-9a-f]{64}:3$')));
    expect(preview.categories.values.toSet(), {state.categories.firstWhere((c) => c.name == '餐饮').id});
    expect(preview.skipped.map((e) => e.reason), ['收入', '转账']);
    expect(state.txns, isEmpty);
    expect(await service.append(preview), 2);
    expect((await backup.preview(await backup.beforeImport.readAsBytes())).count, 0);
    expect(
      state.txns.every((e) => e.origin == EntryOrigin.imported && e.classSource == ClassSource.manual),
      isTrue,
    );
    expect(await state.repo.learnedMappings(), isEmpty);
  });

  test('通用映射要求确认无类型或币种，手动关联分类', () async {
    final source = _file('支出日,实付,种类\n2026/12/3,"1,234.56",小卖部');
    final columns = {CsvColumn.time: 0, CsvColumn.amount: 1, CsvColumn.category: 2};
    await expectLater(service.preview(source), throwsFormatException);
    await expectLater(service.preview(source, mapping: columns), throwsFormatException);
    final preview = await service.preview(source, mapping: columns, confirmedCnyExpenses: true);
    expect(preview.total, 123456);
    expect(state.categoryById(preview.categories['小卖部']!).isFallback, isTrue);
    preview.categories['小卖部'] = state.categories.first.id;
    await service.append(preview);
    expect(state.txns.single.categoryId, state.categories.first.id);
  });

  test('不接受错误日期、金额、币种、非支出或不完整行，也不能略过已知币种列', () async {
    final source = _file(
      '${_generic}2026-02-29,支出,1,CNY,,\n'
      '2026-12-12 24:00,支出,1,CNY,,\n'
      '2026-12-11,支出,1.001,CNY,,\n'
      '2026-12-11,支出,-5,CNY,,\n'
      '2026-12-11,支出,0,CNY,,\n'
      '2026-12-11,支出,"10,01",CNY,,\n'
      '2026-12-11,支出,5,USD,,\n'
      '2026-12-11,支出,5,,,\n'
      '2026-12-11,退款,5,CNY,,\n'
      '2026-12-11,支出,5,CNY,',
    );
    final preview = await service.preview(source);
    expect(preview.skipped, hasLength(10));
    expect(preview.entries, isEmpty);
    await expectLater(
      service.preview(
        source,
        mapping: source.mapping..remove(CsvColumn.currency),
        confirmedCnyExpenses: true,
      ),
      throwsFormatException,
    );
    expect(() => CsvSource.parse([0xff, 0xfd]), throwsFormatException);
    expect(() => _file('a,b\n1,"2'), throwsFormatException);
  });

  test('账本和文件内疑似重复可选，原文件在恢复后、并发预览后也不重入', () async {
    const line = '2026-12-10 09:30,支出,10.00,CNY,早餐,餐饮';
    final source = _file('$_generic$line\n$line');
    final preview = await service.preview(source);
    expect(preview.entries.last.duplicate, CsvDuplicate.inFile);
    expect(preview.selected, hasLength(2));
    final stale = await service.preview(source);
    await service.append(preview);
    expect(await service.append(stale), 0);
    expect((await backup.preview(await backup.beforeImport.readAsBytes())).count, 0);
    await backup.restore(await backup.preview(await backup.export()));
    expect((await service.preview(source)).skipped, hasLength(2));
    final other = await service.preview(_file('$_generic$line'));
    expect(other.entries.single.duplicate, CsvDuplicate.inLedger);
    expect(other.selected, isEmpty);
    other.entries.single.selected = true;
    expect(await service.append(other), 1);
    expect(state.txns, hasLength(3));
  });

  test('只撤销最近批次的未修改行，撤销后可重新导入', () async {
    await service.append(await service.preview(_file('${_generic}2026-12-01,支出,8,CNY,旧记录,日用')));
    final first = (await service.latest())!;
    final source = _file('${_generic}2026-12-02,支出,10,CNY,茶,餐饮\n2026-12-03,支出,10,CNY,咖啡,餐饮');
    await service.append(await service.preview(source));
    expect(await service.undo(first), 0);
    await db.update('transactions', {'note': '改过的备注'}, where: "note = '茶'");
    final latest = (await service.latest())!;
    expect(latest.modified, 1);
    expect(await service.undo(latest), 1);
    expect(state.txns.map((e) => e.note), ['改过的备注', '旧记录']);
    expect(await service.undo(latest), 0);
    final retry = await service.preview(source);
    expect(retry.selected.single.note, '咖啡');
    await service.append(retry);
    expect((await backup.preview(await backup.export())).count, 3);
  });

  test('任一行写入失败则整批回滚', () async {
    final source = _file('${_generic}2026-12-01,支出,8,CNY,水果,餐饮\n2026-12-01,支出,20,CNY,车费,交通');
    final preview = await service.preview(source);
    preview.categories['交通'] = -1;
    await expectLater(service.append(preview), throwsA(isA<DatabaseException>()));
    expect(await db.query('transactions'), isEmpty);
  });
}
