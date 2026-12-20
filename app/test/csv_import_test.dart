@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/backup_service.dart';
import 'package:finny/services/csv_import_service.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

const _header = '类型,分类,二级分类,金额,币种,账户,转出账户,转入账户,备注,时间,标签,附件';
const _generic = '时间,类型,金额,币种,备注,分类\n';

CsvSource _file(String content) => CsvSource.parse(utf8.encode(content));

void main() {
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
