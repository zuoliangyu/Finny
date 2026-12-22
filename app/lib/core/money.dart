/// 金额一律以「分」为整数存储，避免浮点误差。
library;

/// 把分格式化成 `1,926.50`。[decimals] 为 false 时省略小数（四舍五入到元）。
String formatYuan(int cents, {bool decimals = true, bool grouping = true}) {
  final negative = cents < 0;
  var abs = cents.abs();
  String intPart;
  String frac = '';
  if (decimals) {
    intPart = '${abs ~/ 100}';
    frac = '.${(abs % 100).toString().padLeft(2, '0')}';
  } else {
    abs = (abs + 50) ~/ 100;
    intPart = '$abs';
  }
  if (grouping) intPart = _group(intPart);
  return '${negative ? '-' : ''}$intPart$frac';
}

/// 带货币符号的金额，负号放在符号前：`-¥171.00`。
String formatMoney(int cents, {bool decimals = true}) =>
    '${cents < 0 ? '-' : ''}¥${formatYuan(cents.abs(), decimals: decimals)}';

/// 图表坐标轴用的紧凑写法：950 / 1.2k / 3k。
String formatCompact(int cents) {
  final yuan = cents / 100;
  if (yuan.abs() >= 1000) {
    final k = yuan / 1000;
    final text = k == k.roundToDouble() ? k.toStringAsFixed(0) : k.toStringAsFixed(1);
    return '${text}k';
  }
  return yuan.round().toString();
}

/// 解析用户在输入框里填写的金额（元），返回分；无效时返回 null。
int? parseYuan(String text) {
  final cleaned = text.replaceAll(RegExp(r'[,，\s¥￥元]'), '');
  if (cleaned.isEmpty) return null;
  final match = RegExp(r'^\d+(?:\.\d{1,2})?$').firstMatch(cleaned);
  // 万亿以上按误输入处理，避免换算成分时溢出。
  if (match == null || cleaned.split('.').first.length > 12) return null;
  return yuanTextToCents(cleaned);
}

/// `"23.5"` → 2350。调用方保证格式合法。
int yuanTextToCents(String text) {
  final parts = text.split('.');
  final yuan = int.parse(parts[0]);
  var fen = 0;
  if (parts.length > 1) {
    fen = int.parse(parts[1].padRight(2, '0').substring(0, 2));
  }
  return yuan * 100 + fen;
}

String _group(String digits) {
  final buffer = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(',');
    buffer.write(digits[i]);
  }
  return buffer.toString();
}
