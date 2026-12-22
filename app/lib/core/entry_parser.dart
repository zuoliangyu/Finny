import 'package:finny/core/money.dart';

/// 一句话录入的解析结果。
class ParsedEntry {
  const ParsedEntry({
    required this.amountCents,
    required this.note,
    required this.time,
    required this.timeMentioned,
    this.alternatives = const [],
  });

  /// 没识别到金额时为 null。
  final int? amountCents;

  /// 去掉金额和时间词后的描述，用于分类和备注。
  final String note;
  final DateTime time;

  /// 用户是否提到了日期或时间（「昨天」「中午」「14:30」等）。
  final bool timeMentioned;

  /// 句子里有多个没带单位的数字时，其余可能的金额和对应描述，供用户改选。
  final List<({int cents, String note})> alternatives;
}

/// 在本地把「昨天中午吃饭 50」拆成金额、时间和描述，不需要联网。
class EntryParser {
  static final _fullDate = RegExp(
      r'(\d{4})\s*[-/年.]\s*(\d{1,2})\s*[-/月.]\s*(\d{1,2})\s*[日号]?');
  static final _monthDay = RegExp(r'(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]');
  static final _slashDate = RegExp(r'(?<![\d.])(\d{1,2})[/-](\d{1,2})(?![\d.])');
  static final _clock = RegExp(r'(?<![\d.])(\d{1,2})[:：](\d{2})(?!\d)');
  /// 「8点35」是时刻，「8点 35」和「8点30块」里的数字留给金额。
  static final _chineseClock = RegExp(
      r'(?<![\d.])(\d{1,2})\s*点(?:\s*(半)|(\d{1,2})(?![\d.]|\s*[块元])\s*分?|\s+(\d{1,2})\s*分)?');

  /// 支持千分位，以及「35块5」「12元50」这类口语写法。
  static final _amount = RegExp(
      r'([¥￥]\s*)?(?<![\d.])(\d{1,3}(?:,\d{3})+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?)(?!\d)'
      r'(\s*(?:元|块钱|块|rmb|RMB|CNY)'
      r'(?:(\d{1,2})(?![\d.,:：分年小折个杯份件斤瓶包盒袋张次碗串只条位人天晚号月日点岁楼])[毛角]?)?)?');
  static const _unitChars = '个杯份件斤瓶包盒袋张次碗串只条位人天晚号月日点岁楼';

  /// 店名「7-11」不是日期，解析期间用占位符代替。
  static final _sevenEleven = RegExp(r'(?<![\d.])7-11(?!\d)');
  static const _sevenElevenMark = '\uE000';
  static final _latinTail = RegExp(r'[A-Za-z]\s?$');

  /// 相对日期，长词在前，避免「前天」先吃掉「大前天」。
  static const _relativeDays = <String, int>{
    '大前天': -3,
    '前天': -2,
    '昨天': -1,
    '昨日': -1,
    '昨晚': -1,
    '昨早': -1,
    '今天': 0,
    '今日': 0,
    '今早': 0,
    '今晚': 0,
  };

  /// 时段词对应的默认时刻。
  static const _dayParts = <String, int>{
    '凌晨': 1,
    '清晨': 8,
    '早上': 9,
    '早晨': 9,
    '上午': 10,
    '中午': 12,
    '下午': 15,
    '傍晚': 18,
    '晚上': 19,
    '夜里': 21,
    '半夜': 23,
    '深夜': 23,
  };

  /// 只用来推断时刻，不从描述里删掉。
  static const _mealHints = <String, int>{
    '早饭': 8,
    '早餐': 8,
    '午饭': 12,
    '午餐': 12,
    '下午茶': 15,
    '晚饭': 19,
    '晚餐': 19,
    '夜宵': 22,
    '宵夜': 22,
  };

  static const _fillerWords = ['一共花了', '总共花了', '花了', '花费了', '共计', '一共', '总共'];

  static ParsedEntry parse(String input, DateTime now) {
    var text = _normalizeWidth(input.trim()).replaceAll(_sevenEleven, _sevenElevenMark);
    var mentioned = false;

    DateTime? day;
    int? hour;
    int? minute;
    int? partHour;
    String? partWord;

    // 1. 日期
    final full = _fullDate.firstMatch(text);
    if (full != null) {
      final candidate = _validDate(
          int.parse(full[1]!), int.parse(full[2]!), int.parse(full[3]!));
      if (candidate != null) {
        day = candidate;
        text = _cut(text, full);
      }
    }
    if (day == null) {
      final md = _monthDay.firstMatch(text) ?? _slashDate.firstMatch(text);
      if (md != null) {
        final candidate = _inferYear(int.parse(md[1]!), int.parse(md[2]!), now);
        if (candidate != null) {
          day = candidate;
          text = _cut(text, md);
        }
      }
    }
    for (final entry in _relativeDays.entries) {
      final index = text.indexOf(entry.key);
      if (index < 0) continue;
      day ??= _dateOnly(now).add(Duration(days: entry.value));
      if (entry.key.endsWith('晚')) {
        partHour = 19;
        partWord = '晚上';
      } else if (entry.key.endsWith('早')) {
        partHour = 9;
        partWord = '早上';
      }
      text = text.replaceFirst(entry.key, ' ');
      break;
    }
    if (day != null) mentioned = true;

    // 2. 时段
    for (final entry in _dayParts.entries) {
      if (!text.contains(entry.key)) continue;
      if (entry.key == '下午' && text.contains('下午茶')) continue;
      partHour = entry.value;
      partWord = entry.key;
      text = text.replaceFirst(entry.key, ' ');
      mentioned = true;
      break;
    }

    // 3. 具体时刻
    final clock = _clock.firstMatch(text);
    if (clock != null) {
      final h = int.parse(clock[1]!);
      final m = int.parse(clock[2]!);
      if (h <= 23 && m <= 59) {
        hour = h;
        minute = m;
        text = _cut(text, clock);
        mentioned = true;
      }
    } else {
      final cn = _chineseClock.firstMatch(text);
      if (cn != null) {
        final h = int.parse(cn[1]!);
        final m = cn[2] != null ? 30 : int.parse(cn[3] ?? cn[4] ?? '0');
        if (h <= 23 && m <= 59) {
          hour = h;
          minute = m;
          text = _cut(text, cn);
          mentioned = true;
        }
      }
    }
    if (hour != null && hour < 12 && partWord != null) {
      final afternoon = {'下午', '傍晚', '晚上', '夜里'}.contains(partWord);
      final noonEarly = partWord == '中午' && hour < 6;
      if (afternoon || noonEarly) hour += 12;
    } else if (hour == 12 && {'晚上', '夜里', '半夜', '深夜'}.contains(partWord)) {
      // 「晚上12点」算在当天末尾，不记成中午，也不跳到第二天。
      hour = 23;
      minute = 59;
    }

    // 4. 金额
    int? amount;
    final candidates = _amount.allMatches(text).toList();
    RegExpMatch? chosen;
    for (final m in candidates.reversed) {
      if (m[1] != null || m[3] != null) {
        chosen = m;
        break;
      }
    }
    final alternatives = <({int cents, String note})>[];
    if (chosen == null) {
      final plain = candidates.where((m) {
        final rest = text.substring(m.end).trimLeft();
        return (_cents(m) ?? 0) > 0 && (rest.isEmpty || !_unitChars.contains(rest[0]));
      }).toList();
      if (plain.isNotEmpty) {
        chosen = plain.last;
        // 「5999 iPhone 15」末尾是型号：紧跟在英文后面、且前面有更大的数字时让位。
        if (_latinTail.hasMatch(text.substring(0, chosen.start))) {
          for (final m in plain.reversed.skip(1)) {
            if (_cents(m)! <= _cents(chosen!)!) continue;
            chosen = m;
            break;
          }
        }
        for (final m in plain) {
          if (m != chosen) alternatives.add((cents: _cents(m)!, note: _describe(_cut(text, m))));
        }
      }
    }
    if (chosen != null) {
      final cents = _cents(chosen) ?? 0;
      if (cents > 0) {
        amount = cents;
        text = _cut(text, chosen);
      }
    }

    // 5. 描述
    final note = _describe(text);

    // 6. 组合时间
    final baseDay = day ?? _dateOnly(now);
    final isToday = _sameDay(baseDay, now);
    DateTime time;
    if (hour != null) {
      time = DateTime(baseDay.year, baseDay.month, baseDay.day, hour, minute ?? 0);
    } else if (partHour != null) {
      time = DateTime(baseDay.year, baseDay.month, baseDay.day, partHour);
    } else {
      int? meal;
      for (final entry in _mealHints.entries) {
        if (note.contains(entry.key)) {
          meal = entry.value;
          break;
        }
      }
      if (meal != null && (!isToday || meal <= now.hour)) {
        time = DateTime(baseDay.year, baseDay.month, baseDay.day, meal);
      } else if (isToday) {
        time = DateTime(now.year, now.month, now.day, now.hour, now.minute);
      } else {
        time = DateTime(baseDay.year, baseDay.month, baseDay.day, 12);
      }
    }

    return ParsedEntry(
      amountCents: amount,
      note: note,
      time: time,
      timeMentioned: mentioned,
      alternatives: alternatives,
    );
  }

  /// 数字过长时返回 null。「块」后面一位是角，两位是分。
  static int? _cents(RegExpMatch m) {
    final base = parseYuan(m[2]!);
    final tail = m[4];
    if (base == null || tail == null || m[2]!.contains('.')) return base;
    return base + int.parse(tail) * (tail.length == 1 ? 10 : 1);
  }

  static String _describe(String text) {
    for (final word in _fillerWords) {
      text = text.replaceAll(word, ' ');
    }
    return text
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s,，。.!！、;；:：\-]+|[\s,，。.!！、;；:：\-]+$'), '')
        .replaceAll(_sevenElevenMark, '7-11')
        .trim();
  }

  static String _cut(String text, Match m) =>
      '${text.substring(0, m.start)} ${text.substring(m.end)}';

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  static DateTime? _validDate(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final date = DateTime(y, m, d);
    if (date.month != m) return null;
    return date;
  }

  /// 只写了月日时取最近的过去日期：12 月里写「1月3日」指的是今年 1 月。
  static DateTime? _inferYear(int m, int d, DateTime now) {
    final thisYear = _validDate(now.year, m, d);
    if (thisYear == null) return null;
    if (thisYear.isAfter(_dateOnly(now).add(const Duration(days: 1)))) {
      return _validDate(now.year - 1, m, d);
    }
    return thisYear;
  }

  static String _normalizeWidth(String s) {
    final buffer = StringBuffer();
    for (final rune in s.runes) {
      if (rune >= 0xFF10 && rune <= 0xFF19) {
        buffer.writeCharCode(rune - 0xFF10 + 0x30);
      } else if (rune == 0xFF0E) {
        buffer.write('.');
      } else if (rune == 0x3000) {
        buffer.write(' ');
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }
}
