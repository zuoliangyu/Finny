@TestOn('vm')
library;

import 'package:finny/core/classifier.dart';
import 'package:finny/core/trend_data.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:finny/services/settings_store.dart';
import 'package:finny/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

final now = DateTime(2026, 12, 19, 20, 0);

void main() {
  sqfliteFfiInit();
  late Database db;
  late Repository repo;

  setUp(() async {
    db = await FinnyDatabase.open(databaseFactoryFfi, inMemoryDatabasePath);
    repo = Repository(db);
  });

  tearDown(() => db.close());

  Future<int> catId(String name) async => (await repo.categories()).firstWhere((c) => c.name == name).id;

  Future<void> add(int cents, String note, String category, DateTime time) async {
    await repo.saveTxn(
      TxnDraft(amount: cents, note: note, categoryId: await catId(category), time: time, classSource: ClassSource.manual),
      now: now,
    );
  }

  test('默认分类，「其他」排最后', () async {
    final cats = await repo.categories();
    expect(cats.first.name, '餐饮');
    expect(cats.last.name, '其他');
    expect(cats.last.isFallback, isTrue);
  });

  test('预算从设置的周期开始生效，往期不变', () async {
    await repo.setBudget('2026-10', 250000);
    await repo.setBudget('2026-12', 300000);
    expect(await repo.budgetFor('2026-09'), isNull);
    expect(await repo.budgetFor('2026-11'), 250000);
    expect(await repo.budgetFor('2026-12'), 300000);
    expect(await repo.budgetFor('2027-03'), 300000);
    // 在 11 月改预算，会作废 12 月的设置
    await repo.setBudget('2026-11', 280000);
    expect(await repo.budgetFor('2026-12'), 280000);
    expect(await repo.budgetFor('2026-10'), 250000);
  });

  test('学习：同一分类累加次数，换分类重新计数', () async {
    final food = await catId('餐饮');
    final daily = await catId('日用');
    await repo.learn('楼下 便利店!', food);
    await repo.learn('楼下便利店', food);
    var m = (await repo.learnedMappings()).single;
    expect(m.key, '楼下便利店');
    expect(m.hits, 2);
    await repo.learn('楼下便利店', daily);
    m = (await repo.learnedMappings()).single;
    expect(m.categoryId, daily);
    expect(m.hits, 1);
  });

  test('删除分类：账单移到「其他」，学习记录一并删除', () async {
    final pet = await catId('宠物');
    await add(8900, '驱虫药', '宠物', now);
    await repo.learn('驱虫药', pet);
    await repo.deleteCategory(pet);
    final txns = await repo.txnsBetween(DateTime(2026, 12), DateTime(2027));
    expect(txns.single.categoryId, await catId('其他'));
    expect(await repo.learnedMappings(), isEmpty);
    await expectLater(repo.deleteCategory(txns.single.categoryId), throwsStateError);
  });

  test('区间统计', () async {
    await add(3500, '午饭', '餐饮', DateTime(2026, 12, 19, 12));
    await add(400, '地铁', '交通', DateTime(2026, 12, 19, 8));
    await add(7800, '电影', '娱乐', DateTime(2026, 12, 18, 20));
    await add(10000, '上月', '餐饮', DateTime(2026, 11, 30, 23, 59));
    final start = DateTime(2026, 12), end = DateTime(2027);
    expect(await repo.totalBetween(start, end), 11700);
    expect((await repo.dailyTotals(start, end))[DateTime(2026, 12, 19)], 3900);
    expect((await repo.categoryTotals(start, end))[await catId('餐饮')], 3500);
    expect((await repo.txnsBetween(start, end)).first.note, '午饭');
  });

  group('AppState', () {
    late AppState state;
    var aiCalls = 0;

    setUp(() async {
      aiCalls = 0;
      state = AppState(
        repo: repo,
        settingsStore: MemorySettingsStore(
          const AppSettings(activeAiId: 'legacy',
          aiProfiles: [AiConfig(baseUrl: 'https://x', model: 'm', apiKey: 'k')]),
        ),
        clock: () => now,
        aiCall: (config, note, names) async {
          aiCalls++;
          return const AiChoice('宠物', []);
        },
      );
      await state.init();
    });

    test('跨过 80% 和今日额度时提醒', () async {
      await state.setBudget(300000);
      final alerts = await state.save(TxnDraft(
        amount: 240000,
        note: '房租',
        categoryId: await catId('居住'),
        time: now,
        classSource: ClassSource.keyword,
      ));
      expect(alerts, contains('本月预算已用 80%，剩余 ¥600.00'));
      expect(alerts.any((a) => a.startsWith('今日超支')), isTrue);
      expect(state.status!.remaining, 60000);
      expect(state.txns, hasLength(1));
    });

    test('保存后记住描述，下次不再调用 AI', () async {
      final first = await state.suggest('猫抓板');
      expect(first.source, ClassSource.ai);
      expect(aiCalls, 1);
      await state.save(TxnDraft(
        amount: 4500,
        note: '猫抓板',
        categoryId: first.categoryId,
        time: now,
        classSource: first.source,
      ));
      final second = await state.suggest('猫抓板');
      expect(second.source, ClassSource.history);
      expect(second.categoryId, await catId('宠物'));
      expect(aiCalls, 1);
    });

    test('归到「其他」的兜底结果不学习', () async {
      await state.save(TxnDraft(
        amount: 100,
        note: '不知道是什么',
        categoryId: await catId('其他'),
        time: now,
        classSource: ClassSource.fallback,
      ));
      expect(state.learned, isEmpty);
    });

    test('结余顺延加到本月预算', () async {
      await repo.setBudget('2026-11', 300000);
      await add(284620, '上月', '餐饮', DateTime(2026, 11, 15));
      await state.updateSettings(state.settings.copyWith(rollover: true));
      expect(state.status!.budget, 315380);
      expect(state.carry, 15380);
      expect(state.baseBudget, 300000);
    });

    test('月趋势', () async {
      await repo.setBudget('2026-12', 300000);
      await add(3100, '午饭', '餐饮', DateTime(2026, 12, 1, 12));
      await add(6200, '晚饭', '餐饮', DateTime(2026, 12, 19, 19));
      await add(5000, '上月', '餐饮', DateTime(2026, 11, 1, 12));
      final t = await state.trend(TrendMode.month);
      expect(t.days, 31);
      expect(t.current, hasLength(19));
      expect(t.current.first, 3100);
      expect(t.current.last, 9300);
      expect(t.previous, hasLength(30));
      expect(t.previousSameDays, 5000);
      expect(t.projected, (9300 / 19 * 31).round());
      expect(t.history.last.isCurrent, isTrue);
      expect(t.history.last.total, 9300);
    });
  });
}
