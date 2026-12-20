import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../core/classifier.dart';
import '../core/money.dart';
import 'models.dart';

/// 所有数据库读写集中在这里，界面层不直接写 SQL。
class Repository {
  Repository(this.db);

  final Database db;

  // ---------- 分类 ----------

  Future<List<Category>> categories() async {
    final rows = await db.query('categories', orderBy: 'is_fallback, sort, id');
    return rows.map(Category.fromRow).toList();
  }

  Future<int> addCategory({
    required String name,
    required String icon,
    required int color,
    required List<String> keywords,
  }) async {
    final maxSort = await db.rawQuery('SELECT COALESCE(MAX(sort), 0) AS m FROM categories');
    return db.insert('categories', {
      'name': name.trim(),
      'icon': icon.trim(),
      'color': color,
      'keywords': keywords.join(','),
      'sort': (maxSort.first['m'] as int) + 1,
    });
  }

  Future<void> updateCategory(
    int id, {
    required String name,
    required String icon,
    required int color,
    required List<String> keywords,
  }) async {
    await db.update(
      'categories',
      {'name': name.trim(), 'icon': icon.trim(), 'color': color, 'keywords': keywords.join(',')},
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  /// 删除分类：已有账单转到「其他」，学到的对应关系一并删除。
  Future<void> deleteCategory(int id) async {
    await db.transaction((txn) async {
      final fallback = await txn.query('categories',
          columns: ['id'], where: 'is_fallback = 1', limit: 1);
      if (fallback.isEmpty) throw StateError('缺少「其他」分类');
      final fallbackId = fallback.first['id'] as int;
      if (fallbackId == id) throw StateError('「其他」分类不能删除');
      await txn.update('transactions', {'category_id': fallbackId},
          where: 'category_id = ?', whereArgs: [id]);
      await txn.delete('learned', where: 'category_id = ?', whereArgs: [id]);
      await txn.delete('categories', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<int> countTxnsInCategory(int id) async {
    final rows = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM transactions WHERE category_id = ?', [id]);
    return rows.first['c'] as int;
  }

  // ---------- 历史学习 ----------

  Future<List<LearnedMapping>> learnedMappings() async {
    final rows = await db.query('learned', orderBy: 'updated_at DESC');
    return rows.map(LearnedMapping.fromRow).toList();
  }

  /// 记住「这句描述 → 这个分类」。描述为空时不记。
  Future<void> learn(String note, int categoryId, {DateTime? now}) async {
    final key = LocalClassifier.normalize(note);
    if (key.isEmpty) return;
    final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
    // 不用 UPSERT：Android 7–10 自带的 SQLite 不支持。
    await db.transaction((txn) async {
      final rows = await txn.query('learned', where: 'key = ?', whereArgs: [key], limit: 1);
      if (rows.isEmpty) {
        await txn.insert('learned',
            {'key': key, 'category_id': categoryId, 'hits': 1, 'updated_at': ts});
        return;
      }
      final same = rows.first['category_id'] == categoryId;
      await txn.update(
        'learned',
        {
          'category_id': categoryId,
          'hits': same ? (rows.first['hits'] as int) + 1 : 1,
          'updated_at': ts,
        },
        where: 'key = ?',
        whereArgs: [key],
      );
    });
  }

  Future<void> forget(String key) async {
    await db.delete('learned', where: 'key = ?', whereArgs: [key]);
  }

  // ---------- 账单 ----------

  Future<int> saveTxn(TxnDraft draft, {DateTime? now}) async {
    final values = {
      'amount': draft.amount,
      'note': draft.note.trim(),
      'category_id': draft.categoryId,
      'occurred_at': draft.time.millisecondsSinceEpoch,
      'origin': draft.origin.name,
      'class_source': draft.classSource.name,
    };
    if (draft.id == null) {
      return db.insert('transactions', {
        ...values,
        'created_at': (now ?? DateTime.now()).millisecondsSinceEpoch,
      });
    }
    await db.update('transactions', values, where: 'id = ?', whereArgs: [draft.id]);
    return draft.id!;
  }

  Future<void> deleteTxn(int id) async {
    await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
  }

  /// [start, end) 区间内的账单，新的在前。
  Future<List<Txn>> txnsBetween(DateTime start, DateTime end) =>
      searchTxns(range: (start: start, end: end));

  /// 在指定的 [start, end) 或全部时间内查找，金额精确匹配，文本按字面包含匹配。
  Future<List<Txn>> searchTxns({
    String query = '',
    ({DateTime start, DateTime end})? range,
    int? categoryId,
  }) async {
    final conditions = <String>[];
    final args = <Object?>[];
    if (range != null) {
      conditions.add('occurred_at >= ? AND occurred_at < ?');
      args.addAll([range.start.millisecondsSinceEpoch, range.end.millisecondsSinceEpoch]);
    }
    if (categoryId != null) {
      conditions.add('category_id = ?');
      args.add(categoryId);
    }
    final text = query.trim();
    if (text.isNotEmpty) {
      // 较长的数字串按备注查找，避免转成分后超出整数范围。
      final cents = text.length <= 16 ? parseYuan(text) : null;
      final matches = [
        if (cents != null) 'amount = ?',
        'instr(lower(note), lower(?)) > 0',
        'category_id IN (SELECT id FROM categories WHERE instr(lower(name), lower(?)) > 0)',
      ];
      conditions.add('(${matches.join(' OR ')})');
      args.addAll([?cents, text, text]);
    }
    final rows = await db.query(
      'transactions',
      where: conditions.isEmpty ? null : conditions.join(' AND '),
      whereArgs: args,
      orderBy: 'occurred_at DESC, id DESC',
    );
    return rows.map(Txn.fromRow).toList();
  }

  Future<int> totalBetween(DateTime start, DateTime end) async {
    final rows = await db.rawQuery(
      'SELECT COALESCE(SUM(amount), 0) AS s FROM transactions WHERE occurred_at >= ? AND occurred_at < ?',
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return rows.first['s'] as int;
  }

  Future<Map<int, int>> categoryTotals(DateTime start, DateTime end) async {
    final rows = await db.rawQuery(
      'SELECT category_id, SUM(amount) AS s FROM transactions '
      'WHERE occurred_at >= ? AND occurred_at < ? GROUP BY category_id',
      [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    return {for (final r in rows) r['category_id'] as int: r['s'] as int};
  }

  /// 按本地自然日汇总，键为当天 0 点。
  Future<Map<DateTime, int>> dailyTotals(DateTime start, DateTime end) async {
    final rows = await db.query(
      'transactions',
      columns: ['occurred_at', 'amount'],
      where: 'occurred_at >= ? AND occurred_at < ?',
      whereArgs: [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch],
    );
    final result = <DateTime, int>{};
    for (final r in rows) {
      final t = DateTime.fromMillisecondsSinceEpoch(r['occurred_at'] as int);
      final day = DateTime(t.year, t.month, t.day);
      result[day] = (result[day] ?? 0) + (r['amount'] as int);
    }
    return result;
  }

  /// 最近 90 天用得最多的分类，用来补齐备选。
  Future<List<int>> frequentCategoryIds({DateTime? now, int limit = 6}) async {
    final since = (now ?? DateTime.now()).subtract(const Duration(days: 90));
    final rows = await db.rawQuery(
      'SELECT category_id, COUNT(*) AS c FROM transactions WHERE occurred_at >= ? '
      'GROUP BY category_id ORDER BY c DESC LIMIT ?',
      [since.millisecondsSinceEpoch, limit],
    );
    return rows.map((r) => r['category_id'] as int).toList();
  }

  Future<DateTime?> earliestTxnTime() async {
    final rows = await db.rawQuery('SELECT MIN(occurred_at) AS t FROM transactions');
    final t = rows.first['t'] as int?;
    return t == null ? null : DateTime.fromMillisecondsSinceEpoch(t);
  }

  // ---------- 预算 ----------

  /// 某周期适用的预算：生效周期不晚于它的最近一次设置。
  Future<int?> budgetFor(String periodKey) async {
    final rows = await db.query(
      'budget_changes',
      where: 'period_key <= ?',
      whereArgs: [periodKey],
      orderBy: 'period_key DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['amount'] as int;
  }

  /// 从 [periodKey] 开始生效，之后的旧设置作废，之前的周期不受影响。
  Future<void> setBudget(String periodKey, int amount) async {
    await db.transaction((txn) async {
      await txn.delete('budget_changes', where: 'period_key > ?', whereArgs: [periodKey]);
      await txn.insert('budget_changes', {'period_key': periodKey, 'amount': amount},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}
