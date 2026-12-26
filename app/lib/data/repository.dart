import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:finny/core/budget_calc.dart';
import 'package:finny/core/classifier.dart';
import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/models.dart';

typedef SpendingTotals = ({
  int cents, int count, int subscriptionCents, int subscriptionCount,
  Map<String, ({int cents, int count})> categories,
});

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

  Future<void> restoreLearned(LearnedMapping m) async {
    await db.insert('learned', {
      'key': m.key, 'category_id': m.categoryId, 'hits': m.hits,
      'updated_at': m.updatedAt.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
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

  Future<Txn?> txnById(int id) async {
    final rows = await db.query('transactions', where: 'id = ?', whereArgs: [id]);
    return rows.isEmpty ? null : Txn.fromRow(rows.single);
  }

  /// 返回被删除的原始整行，撤销时连同同步标识和导入信息一起写回。
  Future<Map<String, Object?>?> deleteTxn(int id) => db.transaction((txn) async {
        final rows = await txn.query('transactions', where: 'id = ?', whereArgs: [id]);
        await txn.delete('transactions', where: 'id = ?', whereArgs: [id]);
        return rows.firstOrNull;
      });

  Future<void> restoreTxn(Map<String, Object?> row) async {
    await db.insert('transactions', row, conflictAlgorithm: ConflictAlgorithm.ignore);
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

  /// [start, end) 区间内的总支出，以及其中 [todayStart, todayEnd) 的支出。
  Future<({int spent, int today})> totalsBetween(
    DateTime start,
    DateTime end, {
    required DateTime todayStart,
    required DateTime todayEnd,
  }) async {
    final rows = await db.rawQuery('''
      SELECT COALESCE(SUM(amount), 0) AS s,
             COALESCE(SUM(CASE WHEN occurred_at >= ? AND occurred_at < ? THEN amount ELSE 0 END), 0) AS t
      FROM transactions WHERE occurred_at >= ? AND occurred_at < ?
    ''', [
      todayStart.millisecondsSinceEpoch,
      todayEnd.millisecondsSinceEpoch,
      start.millisecondsSinceEpoch,
      end.millisecondsSinceEpoch,
    ]);
    return (spent: rows.first['s'] as int, today: rows.first['t'] as int);
  }

  /// 问答只读取分类汇总，逐笔备注、日期和账单标识不进入结果。
  Future<SpendingTotals> spendingTotals(DateTime start, DateTime end) async {
    final rows = await db.rawQuery('''
      SELECT c.name, COUNT(*) AS n, SUM(t.amount) AS cents,
             SUM(CASE WHEN t.origin = 'subscription' THEN t.amount ELSE 0 END) AS paid,
             SUM(CASE WHEN t.origin = 'subscription' THEN 1 ELSE 0 END) AS charges
      FROM transactions t JOIN categories c ON c.id = t.category_id
      WHERE t.occurred_at >= ? AND t.occurred_at < ?
      GROUP BY c.id ORDER BY cents DESC, c.id
    ''', [start.millisecondsSinceEpoch, end.millisecondsSinceEpoch]);
    final categories = <String, ({int cents, int count})>{};
    var cents = 0, count = 0, paid = 0, charges = 0;
    for (final row in rows) {
      final part = (cents: row['cents'] as int, count: row['n'] as int);
      categories[row['name'] as String] = part;
      cents += part.cents;
      count += part.count;
      paid += row['paid'] as int;
      charges += row['charges'] as int;
    }
    return (cents: cents, count: count, subscriptionCents: paid, subscriptionCount: charges, categories: categories);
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

  Future<BudgetSchedule> budgetSchedule() async => BudgetSchedule(await db.query('budget_changes'));

  Future<int?> budgetFor(String periodKey) async => (await budgetSchedule()).baseFor(periodKey);

  /// 使用同一份事务内快照检查旧预算，避免批量补录时覆盖已设置或沿用的预算。
  Future<int> setPastBudgets(Period first, Period last, int amount, {required bool onlyMissing}) async {
    if (first.startDay != last.startDay || first.start.isAfter(last.start) ||
        (!onlyMissing && first != last) || amount < 0) {
      throw ArgumentError('往月预算区间或金额无效');
    }
    return db.transaction((txn) async {
      final schedule = BudgetSchedule(await txn.query('budget_changes'));
      final batch = txn.batch();
      var count = 0;
      for (var period = first; !period.start.isAfter(last.start); period = period.next) {
        final old = schedule.baseFor(period.key);
        if (old == amount || (onlyMissing && old != null)) continue;
        batch.insert('budget_changes', {
          'period_key': '${BudgetSchedule.singlePrefix}${period.key}',
          'amount': amount,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
        count++;
      }
      if (count > 0) await batch.commit(noResult: true);
      return count;
    });
  }

  /// 只在该周期还没有预算时写入，不影响其他周期。
  Future<void> inheritBudget(String periodKey, int amount) => db.transaction((txn) async {
        if (BudgetSchedule(await txn.query('budget_changes')).baseFor(periodKey) != null) return;
        await txn.insert('budget_changes', {'period_key': periodKey, 'amount': amount});
      });

  /// 从 [periodKey] 开始生效，之后的旧设置作废，之前的周期不受影响。
  Future<void> setBudget(String periodKey, int amount) async {
    await db.transaction((txn) async {
      await txn.delete('budget_changes',
          // 调整起始日可能让原来的上期变成本期，此时新保存的预算优先。
          where: '(period_key > ? AND period_key NOT LIKE ?) OR period_key = ?',
          whereArgs: [periodKey, '${BudgetSchedule.singlePrefix}%', '${BudgetSchedule.singlePrefix}$periodKey']);
      await txn.insert('budget_changes', {'period_key': periodKey, 'amount': amount},
          conflictAlgorithm: ConflictAlgorithm.replace);
    });
  }
}
