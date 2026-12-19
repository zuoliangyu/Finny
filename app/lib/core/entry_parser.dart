import 'money.dart';

/// 一句话录入的解析结果。
class ParsedEntry {
  const ParsedEntry({
    required this.amountCents,
    required this.note,
    required this.time,
    required this.timeMentioned,
  });

  /// 没识别到金额时为 null。
  final int? amountCents;

  /// 去掉金额和时间词后的描述，用于分类和备注。
  final String note;
  final DateTime time;

  /// 用户是否提到了日期或时间（「昨天」「中午」「14:30」等）。
  final bool timeMentioned;
}

/// 在本地把「昨天中午吃饭 50」拆成金额、时间和描述，不需要联网。
class EntryParser {
  static final _fullDate = RegExp(
      r'(\d{4})\s*[-/年.]\s*(\d{1,2})\s*[-/月.]\s*(\d{1,2})\s*[日号]?');
  static final _monthDay = RegExp(r'(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]');
  static final _slashDate = RegExp(r'(?<![\d.])(\d{1,2})[/-](\d{1,2})(?![\d.])');
  static final _clock = RegExp(r'(?<![\d.])(\d{1,2})[:：](\d{2})(?!\d)');
  static final _chineseClock =
      RegExp(r'(?<![\d.])(\d{1,2})\s*点(?:\s*(半)|\s*(\d{1,2})\s*分?)?');
  static final _amount = RegExp(
      r'([¥￥]\s*)?(?<![\d.])(\d+(?:\.\d{1,2})?)(?![\d])(\s*(?:元|块钱|块|rmb|RMB|CNY))?');
  static const _unitChars = '个杯份件斤瓶包盒袋张次碗串只条位人天晚号月日点岁楼';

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
    var text = _normalizeWidth(input.trim());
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
        final m = cn[2] != null ? 30 : (cn[3] != null ? int.parse(cn[3]!) : 0);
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
    if (chosen == null) {
      for (final m in candidates.reversed) {
        final next = m.end < text.length ? text[m.end] : '';
        if (next.isEmpty || !_unitChars.contains(next)) {
          chosen = m;
          break;
        }
      }
    }
    chosen ??= candidates.isNotEmpty ? candidates.last : null;
    if (chosen != null) {
      final cents = yuanTextToCents(chosen[2]!);
      if (cents > 0) {
        amount = cents;
        text = _cut(text, chosen);
      }
    }

    // 5. 描述
    for (final word in _fillerWords) {
      text = text.replaceAll(word, ' ');
    }
    final note = text
        .replaceAll(RegExp(r'\s+'), ' ')
        .replaceAll(RegExp(r'^[\s,，。.!！、;；:：\-]+|[\s,，。.!！、;；:：\-]+$'), '')
        .trim();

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
    );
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
