/// 分类来源：记录是怎么被分到这个分类的。
enum ClassSource {
  history('历史'),
  keyword('关键词'),
  ai('AI'),
  aiKept('AI 已审'),
  confirmed('手动'),
  manual('手动'),
  fallback('默认'),
  rule('规则');

  const ClassSource(this.label);
  final String label;

  bool get aiChecked => this == ClassSource.ai || this == ClassSource.aiKept;

  static ClassSource parse(String? name) => ClassSource.values.firstWhere(
        (e) => e.name == name,
        orElse: () => ClassSource.manual,
      );
}

/// 账单是从哪个渠道来的。
enum EntryOrigin {
  manual,
  imported,
  subscription,
  notification,
  accessibility;

  static EntryOrigin parse(String? name) => EntryOrigin.values.firstWhere(
        (e) => e.name == name,
        orElse: () => EntryOrigin.manual,
      );
}

class Category {
  const Category({
    required this.id,
    required this.name,
    required this.icon,
    required this.color,
    required this.keywords,
    required this.sort,
    required this.isFallback,
  });

  final int id;
  final String name;

  /// 一个字或一个 emoji，显示在色块里。
  final String icon;
  final int color;
  final List<String> keywords;
  final int sort;

  /// 「其他」：匹配不上时的归宿，不能删除。
  final bool isFallback;

  factory Category.fromRow(Map<String, Object?> row) => Category(
        id: row['id'] as int,
        name: row['name'] as String,
        icon: row['icon'] as String,
        color: row['color'] as int,
        keywords: splitKeywords(row['keywords'] as String? ?? ''),
        sort: row['sort'] as int? ?? 0,
        isFallback: (row['is_fallback'] as int? ?? 0) == 1,
      );

  static List<String> splitKeywords(String text) => text
      .split(RegExp(r'[,，、\s]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toSet()
      .toList();
}

class Txn {
  const Txn({
    required this.id,
    required this.amount,
    required this.note,
    required this.categoryId,
    required this.time,
    required this.origin,
    required this.classSource,
  });

  final int id;

  /// 支出金额，单位分，正数。
  final int amount;
  final String note;
  final int categoryId;
  final DateTime time;
  final EntryOrigin origin;
  final ClassSource classSource;

  factory Txn.fromRow(Map<String, Object?> row) => Txn(
        id: row['id'] as int,
        amount: row['amount'] as int,
        note: row['note'] as String? ?? '',
        categoryId: row['category_id'] as int,
        time: DateTime.fromMillisecondsSinceEpoch(row['occurred_at'] as int),
        origin: EntryOrigin.parse(row['origin'] as String?),
        classSource: ClassSource.parse(row['class_source'] as String?),
      );
}

/// 要保存的一笔账（新建或修改）。
class TxnDraft {
  TxnDraft({
    this.id,
    required this.amount,
    required this.note,
    required this.categoryId,
    required this.time,
    this.origin = EntryOrigin.manual,
    required this.classSource,
  });

  final int? id;
  int amount;
  String note;
  int categoryId;
  DateTime time;
  EntryOrigin origin;
  ClassSource classSource;
}

/// 从历史里学到的「描述 → 分类」。
class LearnedMapping {
  const LearnedMapping({
    required this.key,
    required this.categoryId,
    required this.hits,
    required this.updatedAt,
  });

  final String key;
  final int categoryId;
  final int hits;
  final DateTime updatedAt;

  factory LearnedMapping.fromRow(Map<String, Object?> row) => LearnedMapping(
        key: row['key'] as String,
        categoryId: row['category_id'] as int,
        hits: row['hits'] as int? ?? 1,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at'] as int),
      );
}
