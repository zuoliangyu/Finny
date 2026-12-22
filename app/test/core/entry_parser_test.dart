import 'package:finny/core/entry_parser.dart';
import 'package:finny/core/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 19, 10);

  test('千分位、块后带角分和型号数字都取对金额', () {
    for (final (text, cents, note) in [
      ('电脑 5,999元', 599900, '电脑'),
      ('¥1,200 椅子', 120000, '椅子'),
      ('打车35块5', 3550, '打车'),
      ('水果12元50', 1250, '水果'),
      ('35块5个包子', 3500, '5个包子'),
      ('5999 iPhone 15', 599900, 'iPhone 15'),
      ('KFC 35', 3500, 'KFC'),
    ]) {
      final parsed = EntryParser.parse(text, now);
      expect((parsed.amountCents, parsed.note), (cents, note), reason: text);
    }
  });

  test('多个数字都可能是金额时，保留其余候选和对应描述', () {
    final parsed = EntryParser.parse('5999 iPhone 15', now);
    expect(parsed.alternatives, [(cents: 1500, note: '5999 iPhone')]);
    expect(EntryParser.parse('午饭 35', now).alternatives, isEmpty);
    expect(EntryParser.parse('2杯咖啡 35元', now).alternatives, isEmpty);
  });

  test('店名、时刻和下午茶不会互相误认', () {
    final store = EntryParser.parse('7-11 买水 5', now);
    expect((store.amountCents, store.note, store.time.day), (500, '7-11 买水', 19));
    final barbecue = EntryParser.parse('晚上8点 35 烧烤', now);
    expect((barbecue.amountCents, barbecue.time), (3500, DateTime(2026, 12, 19, 20)));
    final clock = EntryParser.parse('昨天晚上8点35 烧烤 60', now);
    expect((clock.amountCents, clock.time), (6000, DateTime(2026, 12, 18, 20, 35)));
    expect(EntryParser.parse('下午茶 30', now).note, '下午茶');
    expect(EntryParser.parse('昨天晚上12点 夜宵 20', now).time, DateTime(2026, 12, 18, 23, 59));
  });

  test('超长数字不抛异常，负数的符号在货币符号前', () {
    expect(parseYuan('9' * 30), isNull);
    expect(EntryParser.parse('测试 ${'9' * 30}', now).amountCents, isNull);
    expect(formatMoney(-17100), '-¥171.00');
    expect(formatMoney(123456), '¥1,234.56');
  });
}
