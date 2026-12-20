import 'package:finny/data/models.dart';

/// 分类建议：首选分类 + 备选 + 来源说明。
class CategorySuggestion {
  const CategorySuggestion({
    required this.categoryId,
    required this.source,
    this.alternatives = const [],
    this.matched,
    this.skipped = const [],
    this.aiError,
  });

  final int categoryId;
  final ClassSource source;
  final List<int> alternatives;

  /// 命中的历史描述或关键词。
  final String? matched;

  /// 依次试过但没命中的环节，用于界面上的「历史 → 关键词 → AI」说明。
  final List<ClassSource> skipped;

  /// AI 调用失败时的原因，界面上提示但不影响保存。
  final String? aiError;
}

/// AI 返回的结果，名称已校验存在于分类列表中。
class AiChoice {
  const AiChoice(this.category, this.alternatives);
  final String category;
  final List<String> alternatives;
}

/// 本地分类：历史 → 关键词。纯 Dart，便于单元测试。
class LocalClassifier {
  LocalClassifier({required this.categories, required this.learned});

  final List<Category> categories;

  /// 归一化后的描述 → 分类 ID。
  final Map<String, int> learned;

  static String normalize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\p{P}\p{S}]+', unicode: true), '');

  /// 历史：完全相同优先，其次是互相包含时最长的那条。
  ({int categoryId, String key})? byHistory(String note) {
    final key = normalize(note);
    if (key.isEmpty) return null;
    final exact = learned[key];
    if (exact != null && _exists(exact)) return (categoryId: exact, key: key);
    String? bestKey;
    for (final candidate in learned.keys) {
      if (candidate.length < 2 || !_exists(learned[candidate]!)) continue;
      final hit = key.contains(candidate) || (key.length >= 2 && candidate.contains(key));
      if (!hit) continue;
      if (bestKey == null || candidate.length > bestKey.length) bestKey = candidate;
    }
    if (bestKey == null) return null;
    return (categoryId: learned[bestKey]!, key: bestKey);
  }

  /// 关键词：所有命中的分类按最长关键词排序。
  List<({int categoryId, String keyword})> byKeyword(String note) {
    final text = normalize(note);
    if (text.isEmpty) return const [];
    final hits = <({int categoryId, String keyword})>[];
    for (final category in categories) {
      String? best;
      for (final keyword in category.keywords) {
        final k = normalize(keyword);
        if (k.isEmpty || !text.contains(k)) continue;
        if (best == null || k.length > best.length) best = keyword;
      }
      if (best != null) hits.add((categoryId: category.id, keyword: best));
    }
    hits.sort((a, b) => normalize(b.keyword).length.compareTo(normalize(a.keyword).length));
    return hits;
  }

  Category get fallback =>
      categories.firstWhere((c) => c.isFallback, orElse: () => categories.last);

  int? idByName(String name) {
    for (final c in categories) {
      if (c.name == name) return c.id;
    }
    return null;
  }

  bool _exists(int id) => categories.any((c) => c.id == id);
}

/// 串起「历史 → 关键词 → AI → 其他」。
class SuggestionPipeline {
  SuggestionPipeline({
    required this.local,
    required this.frequentCategoryIds,
    this.ai,
    this.aiOnlyWhenLocalMisses = true,
  });

  final LocalClassifier local;

  /// 最常用的分类，用来补齐备选。
  final List<int> frequentCategoryIds;

  /// 未配置 AI 时为 null。
  final Future<AiChoice?> Function(String note)? ai;
  final bool aiOnlyWhenLocalMisses;

  Future<CategorySuggestion> suggest(String note) async {
    final skipped = <ClassSource>[];
    final keywordHits = local.byKeyword(note);

    final history = local.byHistory(note);
    if (history != null) {
      return CategorySuggestion(
        categoryId: history.categoryId,
        source: ClassSource.history,
        matched: history.key,
        alternatives: _alternatives(history.categoryId, keywordHits.map((e) => e.categoryId)),
      );
    }
    skipped.add(ClassSource.history);

    final useKeywordFirst = aiOnlyWhenLocalMisses || ai == null;
    if (useKeywordFirst && keywordHits.isNotEmpty) {
      final first = keywordHits.first;
      return CategorySuggestion(
        categoryId: first.categoryId,
        source: ClassSource.keyword,
        matched: first.keyword,
        skipped: skipped,
        alternatives: _alternatives(first.categoryId, keywordHits.skip(1).map((e) => e.categoryId)),
      );
    }
    if (useKeywordFirst) skipped.add(ClassSource.keyword);

    String? aiError;
    if (ai != null && note.trim().isNotEmpty) {
      try {
        final choice = await ai!(note);
        final id = choice == null ? null : local.idByName(choice.category);
        if (id != null) {
          final alts = choice!.alternatives.map(local.idByName).whereType<int>();
          return CategorySuggestion(
            categoryId: id,
            source: ClassSource.ai,
            skipped: skipped,
            alternatives: _alternatives(id, [...alts, ...keywordHits.map((e) => e.categoryId)]),
          );
        }
        aiError = 'AI 返回的分类不在列表里';
      } catch (e) {
        aiError = e.toString();
      }
      skipped.add(ClassSource.ai);
    }

    // AI 不可用时，关键词仍然可以兜底。
    if (!useKeywordFirst && keywordHits.isNotEmpty) {
      final first = keywordHits.first;
      return CategorySuggestion(
        categoryId: first.categoryId,
        source: ClassSource.keyword,
        matched: first.keyword,
        skipped: skipped,
        aiError: aiError,
        alternatives: _alternatives(first.categoryId, keywordHits.skip(1).map((e) => e.categoryId)),
      );
    }

    final fallback = local.fallback.id;
    return CategorySuggestion(
      categoryId: fallback,
      source: ClassSource.fallback,
      skipped: skipped,
      aiError: aiError,
      alternatives: _alternatives(fallback, const []),
    );
  }

  List<int> _alternatives(int chosen, Iterable<int> preferred) {
    final result = <int>[];
    for (final id in [...preferred, ...frequentCategoryIds]) {
      if (id == chosen || result.contains(id)) continue;
      if (!local.categories.any((c) => c.id == id && !c.isFallback)) continue;
      result.add(id);
      if (result.length == 3) break;
    }
    return result;
  }
}
