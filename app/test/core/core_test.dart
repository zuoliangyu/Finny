import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/core/entry_parser.dart';
import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';
import 'package:finny/services/ai/ai_client.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 12, 19, 20, 0);

Category cat(int id, String name, List<String> keywords, {bool fallback = false}) => Category(
      id: id,
      name: name,
      icon: name.substring(0, 1),
      color: 0xFF000000,
      keywords: keywords,
      sort: id,
      isFallback: fallback,
    );

final cats = [
  cat(1, '餐饮', ['饭', '奶茶', '咖啡', '瑞幸']),
  cat(2, '交通', ['地铁', '打车']),
  cat(3, '日用', ['盒马', '纸巾', '洗衣液']),
  cat(4, '宠物', ['猫粮']),
  cat(5, '娱乐', ['电影']),
  cat(9, '其他', [], fallback: true),
];

void main() {
  group('金额', () {
    test('格式化与解析', () {
      expect(formatYuan(192650), '1,926.50');
      expect(formatYuan(-27), '-0.27');
      expect(formatYuan(892300, decimals: false), '8,923');
      expect(parseYuan('23.5'), 2350);
      expect(parseYuan('¥1,200'), 120000);
      expect(parseYuan('1.234'), isNull);
      expect(parseYuan(''), isNull);
      expect(formatCompact(300000), '3k');
      expect(formatCompact(125000), '1.3k');
    });
  });

  group('一句话解析', () {
    test('午饭 35：金额 + 用餐时间推断', () {
      final r = EntryParser.parse('午饭 35', now);
      expect(r.amountCents, 3500);
      expect(r.note, '午饭');
      expect(r.time, DateTime(2026, 12, 19, 12));
      expect(r.timeMentioned, isFalse);
    });

    test('昨天中午吃饭50', () {
      final r = EntryParser.parse('昨天中午吃饭50', now);
      expect(r.amountCents, 5000);
      expect(r.note, '吃饭');
      expect(r.time, DateTime(2026, 12, 18, 12));
      expect(r.timeMentioned, isTrue);
    });

    test('带单位和货币符号', () {
      expect(EntryParser.parse('打车 23.5元', now).amountCents, 2350);
      final r = EntryParser.parse('¥15.9 瑞幸', now);
      expect(r.amountCents, 1590);
      expect(r.note, '瑞幸');
    });

    test('数量词后的数字不当金额', () {
      expect(EntryParser.parse('咖啡 2 杯', now).amountCents, isNull);
      expect(EntryParser.parse('2杯奶茶', now).amountCents, isNull);
      expect(EntryParser.parse('咖啡 2 杯 35 元', now).amountCents, 3500);
      final r = EntryParser.parse('3杯奶茶 45', now);
      expect(r.amountCents, 4500);
      expect(r.note, '3杯奶茶');
    });

    test('晚上8点 → 20:00', () {
      final r = EntryParser.parse('晚上8点 烧烤 60', now);
      expect(r.amountCents, 6000);
      expect(r.note, '烧烤');
      expect(r.time, DateTime(2026, 12, 19, 20));
    });

    test('具体日期和时刻', () {
      final a = EntryParser.parse('12月3日 买书 30', now);
      expect(a.time, DateTime(2026, 12, 3, 12));
      expect(a.note, '买书');
      final b = EntryParser.parse('14:30 咖啡 28', now);
      expect(b.time, DateTime(2026, 12, 19, 14, 30));
      expect(b.amountCents, 2800);
    });

    test('去掉「花了」', () {
      final r = EntryParser.parse('午饭花了35', now);
      expect(r.note, '午饭');
      expect(r.amountCents, 3500);
    });

    test('没有金额', () {
      expect(EntryParser.parse('吃饭', now).amountCents, isNull);
    });
  });

  group('预算周期', () {
    test('每月 1 号起', () {
      final p = Period.containing(now, 1);
      expect(p.start, DateTime(2026, 12, 1));
      expect(p.end, DateTime(2027, 1, 1));
      expect(p.days, 31);
      expect(p.key, '2026-12');
      expect(p.label, '2026年12月');
    });

    test('每月 10 号起', () {
      final p = Period.containing(DateTime(2026, 12, 5), 10);
      expect(p.start, DateTime(2026, 11, 10));
      expect(p.end, DateTime(2026, 12, 10));
      expect(p.key, '2026-11');
      expect(p.label, '11月10日–12月9日');
      expect(p.next.key, '2026-12');
    });

    test('起始日限制在 28 号以内', () {
      expect(Period.containing(DateTime(2026, 2, 28), 31).start, DateTime(2026, 2, 28));
    });
  });

  group('预算计算', () {
    test('与原型数字一致：今日还可花 ¥2.73', () {
      final s = BudgetCalculator.compute(
        period: Period.containing(now, 1),
        budget: 300000,
        spent: 192650,
        spentToday: 8650,
        now: now,
      );
      expect(s.remaining, 107350);
      expect(s.daysLeft, 13);
      expect(s.dailyQuota, 8923);
      expect(s.todayAllowance, 273);
      expect(s.timeRatio, closeTo(19 / 31, 1e-9));
      expect(s.overToday, isFalse);
    });

    test('往期只看总数', () {
      final s = BudgetCalculator.compute(
        period: Period.containing(DateTime(2026, 11, 5), 1),
        budget: 300000,
        spent: 321240,
        spentToday: 0,
        now: now,
      );
      expect(s.isCurrent, isFalse);
      expect(s.overBudget, isTrue);
      expect(s.todayAllowance, isNull);
    });

    test('结余与超支按正负值全额顺延', () {
      expect(BudgetCalculator.carryOver(previousBudget: 300000, previousSpent: 284620), 15380);
      expect(BudgetCalculator.carryOver(previousBudget: 300000, previousSpent: 321240), -21240);
      expect(BudgetCalculator.carryOver(previousBudget: -21240, previousSpent: 100), -21340);
      expect(BudgetCalculator.carryOver(previousBudget: 0, previousSpent: 100), -100);
      expect(BudgetCalculator.carryOver(previousBudget: null, previousSpent: 100), 0);
    });
  });

  group('分类', () {
    test('历史优先于关键词', () async {
      final local = LocalClassifier(categories: cats, learned: {'公司楼下咖啡': 3});
      final s = await SuggestionPipeline(local: local, frequentCategoryIds: const []).suggest('公司楼下咖啡');
      expect(s.categoryId, 3);
      expect(s.source, ClassSource.history);
    });

    test('历史按包含关系匹配', () {
      final local = LocalClassifier(categories: cats, learned: {'驱虫药': 4});
      expect(local.byHistory('给猫买驱虫药')?.categoryId, 4);
    });

    test('关键词取最长命中', () async {
      final local = LocalClassifier(categories: cats, learned: const {});
      final s = await SuggestionPipeline(local: local, frequentCategoryIds: const [1, 2]).suggest('盒马买纸巾洗衣液');
      expect(s.categoryId, 3);
      expect(s.source, ClassSource.keyword);
      expect(s.matched, '洗衣液');
      expect(s.skipped, [ClassSource.history]);
      expect(s.alternatives, [1, 2]);
    });

    test('本地都没命中时才调用 AI', () async {
      var calls = 0;
      final local = LocalClassifier(categories: cats, learned: const {});
      final pipeline = SuggestionPipeline(
        local: local,
        frequentCategoryIds: const [],
        ai: (note) async {
          calls++;
          return const AiChoice('宠物', ['日用']);
        },
      );
      expect((await pipeline.suggest('地铁')).source, ClassSource.keyword);
      expect(calls, 0);
      final s = await pipeline.suggest('猫抓板');
      expect(calls, 1);
      expect(s.categoryId, 4);
      expect(s.source, ClassSource.ai);
      expect(s.alternatives.first, 3);
      expect(s.skipped, [ClassSource.history, ClassSource.keyword]);
    });

    test('AI 失败时归到「其他」并带上原因', () async {
      final local = LocalClassifier(categories: cats, learned: const {});
      final s = await SuggestionPipeline(
        local: local,
        frequentCategoryIds: const [],
        ai: (_) async => throw AiException('超时'),
      ).suggest('猫抓板');
      expect(s.categoryId, 9);
      expect(s.source, ClassSource.fallback);
      expect(s.aiError, '超时');
    });

    test('关闭「只在本地匹配不上时调用」后 AI 先于关键词，失败再用关键词', () async {
      final local = LocalClassifier(categories: cats, learned: const {});
      final s = await SuggestionPipeline(
        local: local,
        frequentCategoryIds: const [],
        aiOnlyWhenLocalMisses: false,
        ai: (_) async => throw AiException('断网'),
      ).suggest('地铁');
      expect(s.categoryId, 2);
      expect(s.source, ClassSource.keyword);
      expect(s.aiError, '断网');
    });
  });

  group('AI 回复', () {
    final names = cats.map((c) => c.name).toList();

    test('从代码块中取 JSON，过滤不存在的分类', () {
      final c = AiClassifierClient.parseChoice(
          '```json\n{"category":"餐饮","alternatives":["娱乐","不存在","餐饮"]}\n```', names);
      expect(c?.category, '餐饮');
      expect(c?.alternatives, ['娱乐']);
    });

    test('分类不在列表里时返回 null', () {
      expect(AiClassifierClient.parseChoice('{"category":"旅游"}', names), isNull);
      expect(AiClassifierClient.parseChoice('我觉得是餐饮', names), isNull);
    });

    test('兼容旧接口地址，优先 Messages，保留原 Chat 兜底', () {
      const a = AiConfig(baseUrl: 'https://api.deepseek.com/v1/', apiKey: 'k', model: 'm');
      expect(a.endpoint.toString(), 'https://api.deepseek.com/anthropic/v1/messages');
      expect(a.endpointFor(AiProtocol.chat).toString(), 'https://api.deepseek.com/v1/chat/completions');
      const b = AiConfig(baseUrl: 'https://x.cn/v1/chat/completions', apiKey: 'k', model: 'm');
      expect(b.endpoint.toString(), 'https://x.cn/v1/messages');
      expect(b.endpointFor(AiProtocol.chat).toString(), b.baseUrl);
    });
  });
}
