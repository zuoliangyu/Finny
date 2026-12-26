import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:finny/core/period.dart';

/// 备份与同步共用的账本格式。finny-3 起订阅日期不再带时区。
const ledgerFormat = 'finny-3';

/// 旧版把订阅日期存成本地零点的时间戳，换算成与时区无关的日期。
int dayFromMillis(int ms) => dayKey(DateTime.fromMillisecondsSinceEpoch(ms));

/// 就地换算一条旧版订阅记录。已经是纯日期的保持不变。
void upgradeSubscriptionDates(Map<String, Object?> row) {
  for (final field in const ['start_date', 'next_due']) {
    // 纯日期固定八位，时间戳落在这个范围内只可能是 1970 年 1 月 2 日前后。
    if (row[field] case final int ms when ms < 10000101 || ms > 99991231) row[field] = dayFromMillis(ms);
  }
}

/// 账本由更新的版本创建，旧程序不能打开，否则会破坏结构。
class LedgerTooNewException implements Exception {
  const LedgerTooNewException();

  @override
  String toString() => '账本由更新版本的 Finny 创建';
}

/// 数据库结构与默认数据。
class FinnyDatabase {
  static const version = 4;

  static Future<Database> open(DatabaseFactory factory, String path) async {
    await _keepOriginal(path);
    return factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: version,
        onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
        onCreate: (db, _) => _create(db),
        onUpgrade: (db, oldVersion, newVersion) async {
          // v3 之前的结构只在开发阶段用过，不再支持。
          if (oldVersion < 3) throw UnsupportedError('账本版本过旧，无法打开');
          await _migrate3to4(db);
        },
        onDowngrade: (_, _, _) => throw const LedgerTooNewException(),
      ),
    );
  }

  /// 升级结构前在旁边留一份原数据库。复制不成功就不升级。
  static Future<void> _keepOriginal(String path) async {
    if (path == inMemoryDatabasePath) return;
    final file = File(path);
    if (!await file.exists()) return;
    final old = await _fileVersion(file);
    if (old > 0 && old < version) await file.copy('$path.v$old.bak');
  }

  /// 直接读 SQLite 文件头的 user_version，省去为了查版本再开关一次数据库。
  /// 不是 SQLite 文件时返回 0，交给后面的打开流程报错。
  static Future<int> _fileVersion(File file) async {
    final handle = await file.open();
    try {
      final header = await handle.read(64);
      if (header.length < 64 || String.fromCharCodes(header, 0, 16) != 'SQLite format 3\u0000') return 0;
      return ByteData.sublistView(header).getUint32(60, Endian.big);
    } finally {
      await handle.close();
    }
  }

  static Future<void> _create(Database db) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL UNIQUE,
        icon TEXT NOT NULL,
        color INTEGER NOT NULL,
        keywords TEXT NOT NULL DEFAULT '',
        sort INTEGER NOT NULL DEFAULT 0,
        is_fallback INTEGER NOT NULL DEFAULT 0
      )''');
    batch.execute('''
      CREATE TABLE transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        amount INTEGER NOT NULL CHECK (amount > 0),
        note TEXT NOT NULL DEFAULT '',
        category_id INTEGER NOT NULL REFERENCES categories(id),
        occurred_at INTEGER NOT NULL,
        created_at INTEGER NOT NULL,
        origin TEXT NOT NULL DEFAULT 'manual',
        class_source TEXT NOT NULL DEFAULT 'manual'
      )''');
    batch.execute('CREATE INDEX idx_tx_time ON transactions(occurred_at)');
    batch.execute('CREATE INDEX idx_tx_category ON transactions(category_id, occurred_at)');
    batch.execute('''
      CREATE TABLE learned (
        key TEXT PRIMARY KEY,
        category_id INTEGER NOT NULL REFERENCES categories(id) ON DELETE CASCADE,
        hits INTEGER NOT NULL DEFAULT 1,
        updated_at INTEGER NOT NULL
      )''');
    // 持续生效的月预算和单月补录共用此表，键的格式见 BudgetSchedule。
    batch.execute('''
      CREATE TABLE budget_changes (
        period_key TEXT PRIMARY KEY,
        amount INTEGER NOT NULL CHECK (amount >= 0)
      )''');
    batch.execute(_createSubscriptionsSQL);
    for (var i = 0; i < defaultCategories.length; i++) {
      final c = defaultCategories[i];
      batch.insert('categories', {
        'name': c.name,
        'icon': c.icon,
        'color': c.color,
        'keywords': c.keywords.join(','),
        'sort': i,
        'is_fallback': c.fallback ? 1 : 0,
      });
    }
    await batch.commit(noResult: true);
    await _addSync(db);
    await _migrate3to4(db);
  }

  /// 订阅日期改为纯日期，同步基线从一行大 JSON 拆成每条记录一行。
  static Future<void> _migrate3to4(Database db) async {
    // 早期程序没有降级保护，打开过 v4 账本后只把版本号改回 3，表和纯日期都还在。
    await db.execute('DROP TABLE IF EXISTS sync_rows');
    await db.execute('CREATE TABLE sync_rows (key TEXT PRIMARY KEY, version TEXT NOT NULL)');
    final batch = db.batch();
    for (final row in await db.query('subscriptions')) {
      final dates = {'start_date': row['start_date'], 'next_due': row['next_due']};
      upgradeSubscriptionDates(dates);
      batch.update('subscriptions', dates, where: 'id = ?', whereArgs: [row['id']]);
    }
    final size = await db.rawQuery('SELECT length(document) AS n FROM sync_state WHERE id = 1');
    if (size.isNotEmpty) {
      // Android 单行最多读取约 2 MB，旧基线可能已经超限，只能分段取出。
      const step = 200000;
      final text = StringBuffer();
      for (var at = 1; at <= (size.single['n'] as int); at += step) {
        final part = await db.rawQuery('SELECT substr(document, ?, ?) AS s FROM sync_state WHERE id = 1', [at, step]);
        text.write(part.single['s']);
      }
      try {
        final state = jsonDecode(text.toString()) as Map<String, dynamic>;
        final rows = state.remove('rows');
        if (rows is! Map<String, dynamic>) throw const FormatException('同步基线不完整');
        for (final MapEntry(:key, :value) in rows.entries) {
          if (key.startsWith('s:') && value['d'] != null) upgradeSubscriptionDates(value['d'] as Map<String, dynamic>);
          batch.insert('sync_rows', {'key': key, 'version': jsonEncode(value)});
        }
        batch.update('sync_state', {'document': jsonEncode({...state, 'revision': 0})}, where: 'id = 1');
      } on FormatException {
        // 基线损坏不影响账本，下次同步重新预览即可。
        batch.delete('sync_state');
      }
    }
    await batch.commit(noResult: true);
  }

  /// 新账本的同步标识与导入标记。跨设备身份与本地自增序号独立。
  static Future<void> _addSync(Database db) async {
    // 仅属于本机。还原备份时清除同步基线，防止把旧快照的缺项误认为删除。
    await db.execute('CREATE TABLE sync_state (id INTEGER PRIMARY KEY, document TEXT NOT NULL)');
    await db.execute('CREATE TABLE skipped_charges (sync_id TEXT PRIMARY KEY)');
    for (final table in ['categories', 'transactions', 'subscriptions']) {
      await db.execute("ALTER TABLE $table ADD COLUMN sync_id TEXT NOT NULL DEFAULT ''");
      if (table == 'categories') {
        // 各设备初始化时使用同一套预置分类，即使后来改了名称也能识别。
        await db.execute('''
          UPDATE categories SET sync_id = CASE
            WHEN is_fallback = 1 THEN 'seed:fallback'
            WHEN id BETWEEN 1 AND ${defaultCategories.length} THEN 'seed:' || id
            ELSE lower(hex(randomblob(16))) END''');
      } else {
        await db.execute('UPDATE $table SET sync_id = lower(hex(randomblob(16)))');
      }
      await db.execute('CREATE UNIQUE INDEX idx_${table}_sync ON $table(sync_id)');
      await db.execute('''
        CREATE TRIGGER ${table}_assign_id AFTER INSERT ON $table
        WHEN NEW.sync_id = '' BEGIN
          UPDATE $table SET sync_id = lower(hex(randomblob(16))) WHERE id = NEW.id;
        END''');
    }
    await db.execute("ALTER TABLE transactions ADD COLUMN import_batch TEXT NOT NULL DEFAULT ''");
    await db.execute('ALTER TABLE transactions ADD COLUMN import_modified INTEGER NOT NULL DEFAULT 0');
    await db.execute('''
      CREATE TRIGGER mark_edited_import
      AFTER UPDATE OF amount, note, category_id, occurred_at ON transactions
      WHEN OLD.import_batch <> '' AND OLD.import_modified = 0
        AND (OLD.amount <> NEW.amount OR OLD.note <> NEW.note
          OR OLD.category_id <> NEW.category_id OR OLD.occurred_at <> NEW.occurred_at)
      BEGIN
        UPDATE transactions SET import_modified = 1 WHERE id = NEW.id;
      END''');
  }

  static const _createSubscriptionsSQL = '''
    CREATE TABLE subscriptions (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      name TEXT NOT NULL,
      icon TEXT NOT NULL DEFAULT '📦',
      color INTEGER NOT NULL DEFAULT 0xFF2F7D5B,
      amount_cents INTEGER NOT NULL CHECK (amount_cents > 0),
      currency TEXT NOT NULL DEFAULT 'CNY',
      cycle_unit TEXT NOT NULL DEFAULT 'month',
      cycle_every INTEGER NOT NULL DEFAULT 1,
      start_date INTEGER NOT NULL,
      next_due INTEGER NOT NULL,
      category_id INTEGER REFERENCES categories(id) ON DELETE SET NULL,
      note TEXT NOT NULL DEFAULT '',
      status TEXT NOT NULL DEFAULT 'active',
      auto_record INTEGER NOT NULL DEFAULT 1,
      created_at INTEGER NOT NULL
    )''';
}

class DefaultCategory {
  const DefaultCategory(this.name, this.icon, this.color, this.keywords, {this.fallback = false});
  final String name;
  final String icon;
  final int color;
  final List<String> keywords;
  final bool fallback;
}

const defaultCategories = <DefaultCategory>[
  DefaultCategory('餐饮', '餐', 0xFFC46A24, [
    '饭', '餐', '外卖', '奶茶', '咖啡', '火锅', '烧烤', '面', '粉', '饺子', '包子', '早点',
    '麦当劳', '肯德基', '星巴克', '瑞幸', '饿了么', '美团外卖', '食堂', '夜宵', '宵夜', '小吃', '甜品',
  ]),
  DefaultCategory('交通', '交', 0xFF3B6AA8, [
    '地铁', '公交', '打车', '滴滴', '出租', '高铁', '火车', '动车', '机票', '航班', '加油', '停车',
    '过路费', '共享单车', '单车', '充电桩',
  ]),
  DefaultCategory('购物', '购', 0xFFB8455C, [
    '淘宝', '京东', '拼多多', '天猫', '衣服', '鞋', '裤', '外套', '包包', '数码', '耳机', '手机壳',
  ]),
  DefaultCategory('日用', '日', 0xFF2F7D5B, [
    '超市', '便利店', '盒马', '纸巾', '洗衣液', '牙膏', '洗发水', '沐浴露', '日用品', '垃圾袋', '水果', '买菜', '菜市场',
  ]),
  DefaultCategory('娱乐', '娱', 0xFF6A5ACD, [
    '电影', '游戏', 'ktv', '演唱会', '剧本杀', '密室', '会员', '视频会员', '网吧', '景点', '门票',
  ]),
  DefaultCategory('居住', '住', 0xFF8A6A3C, [
    '房租', '水费', '电费', '燃气', '煤气', '物业', '宽带', '暖气',
  ]),
  DefaultCategory('通讯', '讯', 0xFF4F7C8A, ['话费', '流量', '充值话费']),
  DefaultCategory('医疗', '医', 0xFF2D8790, ['医院', '挂号', '药店', '买药', '体检', '牙医', '门诊']),
  DefaultCategory('宠物', '宠', 0xFFB07D12, ['猫粮', '狗粮', '猫砂', '宠物', '驱虫', '疫苗']),
  DefaultCategory('学习', '学', 0xFF5B6B80, ['书', '课程', '培训', '考试', '文具']),
  DefaultCategory('人情', '情', 0xFFA8637D, ['红包', '礼物', '份子钱', '请客']),
  DefaultCategory('其他', '其', 0xFF7D847F, [], fallback: true),
];
