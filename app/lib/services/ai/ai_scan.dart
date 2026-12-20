import 'dart:async';
import 'dart:math' as math;

import 'package:finny/data/models.dart';
import 'package:finny/data/repository.dart';
import 'package:finny/services/ai/ai_client.dart';

typedef _Candidate = ({String key, Txn txn});
typedef AiBatchCall = Future<List<String?>> Function(List<String> notes, List<String> categories);

class AiScanResult {
  AiScanResult(this._item, this.original, this.proposed);

  final _Candidate _item;
  final Category original;
  final Category proposed;
  Txn get txn => _item.txn;
  bool get changed => original.id != proposed.id;
  bool accept = true;
}

/// 一次扫描只持有候选快照。模型返回后先预览，用户确认才在本机事务中写入。
class AiScan {
  AiScan._(this._repo, this.config, this._classify, this._categories);

  final Repository _repo;
  final AiConfig config;
  final AiBatchCall? _classify;
  final List<Category> _categories;
  final _groups = <String, List<_Candidate>>{};
  final results = <AiScanResult>[];
  int skipped = 0;
  int total = 0;
  int completed = 0;
  // 同一条去重备注只保留最近一次失败原因，重试成功后即移除。
  final _failures = <String, String>{};
  int get failed => completed - results.length;
  int get failedNoteCount => _failures.length;
  Map<String, int> get failureReasons {
    final counts = <String, int>{};
    for (final e in _failures.entries) {
      counts[e.value] = (counts[e.value] ?? 0) + _groups[e.key]!.length;
    }
    return counts;
  }

  int requests = 0;
  int? _retryCount;
  bool get retrying => _running && _retryCount != null;
  int get requestCount => _retryCount ?? _groups.length;
  int get batchSize => config.scanBatchSize;
  int get batchCount => (requestCount + batchSize - 1) ~/ batchSize;
  int inFlight = 0;
  int processedNotes = 0;
  late int concurrency = config.scanConcurrency;
  final _elapsed = Stopwatch();
  var _halt = Completer<void>();
  Duration _resumeAt = Duration.zero;
  int get waitSeconds => math.max(0, ((_resumeAt - _elapsed.elapsed).inMilliseconds / 1000).ceil());
  double get notesPerSecond => processedNotes * 1000 / math.max(1, _elapsed.elapsedMilliseconds);
  int? get remainingSeconds => processedNotes == 0 || stopped || failedRepeatedly
      ? null : ((requestCount - processedNotes) / notesPerSecond).ceil();
  bool stopped = false;
  bool failedRepeatedly = false;
  bool _running = false;

  static Future<AiScan> prepare(
    Repository repo,
    AiConfig config,
    AiBatchCall? classify,
  ) async {
    if (!config.isComplete) throw StateError('请先保存 AI 配置');
    final scan = AiScan._(repo, config, classify, await repo.categories());
    final rows = await repo.db.query('transactions', orderBy: 'occurred_at DESC, id DESC');
    for (final row in rows) {
      final t = Txn.fromRow(row);
      final note = t.note.trim();
      // 旧版自动导入也使用 manual。已经编辑过的导入行按手动分类保护。
      final originalImport = t.origin == EntryOrigin.imported && row['import_modified'] == 0;
      final eligible = switch (t.classSource) {
        ClassSource.manual => originalImport && row['class_source'] == 'manual',
        ClassSource.keyword || ClassSource.rule || ClassSource.history || ClassSource.fallback => true,
        _ => false,
      };
      if (!eligible || note.isEmpty) {
        scan.skipped++;
        continue;
      }
      scan._groups.putIfAbsent(note, () => []).add((key: row['sync_id'] as String, txn: t));
      scan.total++;
    }
    return scan;
  }

  void stop() {
    stopped = true;
    if (!_halt.isCompleted) _halt.complete();
  }

  void _slowDown(Duration delay) {
    concurrency = math.max(1, concurrency ~/ 2);
    final until = _elapsed.elapsed + delay;
    if (until > _resumeAt) _resumeAt = until;
  }

  bool _record(List<String> notes, List<String?> replies, String? error) {
    var anySuccess = false;
    for (var i = 0; i < notes.length; i++) {
      final note = notes[i];
      final group = _groups[note]!;
      final proposed = i < replies.length ? replies[i] : null;
      final category = _categories.where((c) => c.name == proposed).firstOrNull;
      if (category == null) {
        _failures[note] = error ?? '模型漏答、编号重复或分类无效';
      } else {
        _failures.remove(note);
        anySuccess = true;
        for (final row in group) {
          final old = _categories.firstWhere((c) => c.id == row.txn.categoryId);
          results.add(AiScanResult(row, old, category));
        }
      }
      if (!retrying) completed += group.length;
    }
    processedNotes += notes.length;
    return anySuccess;
  }

  Future<void> run(void Function() onProgress) async {
    if (_running || requests != 0) throw StateError('扫描已开始');
    await _dispatch(_groups.keys.toList(growable: false), onProgress);
  }

  Future<void> retryFailed(void Function() onProgress) async {
    if (_running) throw StateError('扫描尚未结束');
    if (_failures.isEmpty) return;
    // 快照固定本轮范围。重试中途停止时，未派发的失败项仍保留在原清单中。
    final notes = _failures.keys.toList(growable: false);
    _retryCount = notes.length;
    _halt = Completer<void>();
    stopped = false;
    failedRepeatedly = false;
    _elapsed.reset();
    _resumeAt = Duration.zero;
    concurrency = config.scanConcurrency;
    processedNotes = 0;
    requests = 0;
    await _dispatch(notes, onProgress);
  }

  Future<void> _dispatch(List<String> notes, void Function() onProgress) async {
    _running = true;
    final names = _categories.map((c) => c.name).toList();
    final client = _classify == null ? AiClassifierClient.forScan(config) : null;
    final classify = _classify ?? client!.classifyBatch;
    var consecutiveFailures = 0;
    var next = 0;
    _elapsed.start();

    Future<void> worker() async {
      while (!_halt.isCompleted && next < notes.length) {
        // 降速时只收回空闲位置，已经发送的请求正常完成。
        if (inFlight >= concurrency) return;
        final delay = _resumeAt - _elapsed.elapsed;
        if (delay > Duration.zero) {
          await _halt.future.timeout(delay, onTimeout: () {});
          continue;
        }
        final end = math.min(notes.length, next + batchSize);
        final batch = notes.sublist(next, end);
        next = end;
        requests++;
        inFlight++;
        List<String?> replies = const [];
        String? reason;
        try {
          replies = await classify(batch, names);
        } on AiException catch (e) {
          if (e.retryAfter != null) _slowDown(e.retryAfter!);
          reason = e.scanReason ?? '接口调用失败，请在 AI 配置中测试连接';
        } on Exception {
          reason = '请求失败，请检查接口地址和网络连接';
        } finally {
          inFlight--;
        }
        final success = _record(batch, replies, reason);
        consecutiveFailures = success ? 0 : consecutiveFailures + 1;
        if (consecutiveFailures >= 3 && !_halt.isCompleted) {
          failedRepeatedly = true;
          _halt.complete();
        }
        onProgress();
      }
    }

    try {
      await Future.wait(List.generate(math.min(concurrency, batchCount), (_) => worker()));
    } finally {
      _elapsed.stop();
      client?.close();
      results.sort((a, b) {
        final byTime = b.txn.time.compareTo(a.txn.time);
        return byTime != 0 ? byTime : b.txn.id.compareTo(a.txn.id);
      });
      _running = false;
    }
  }

  Future<int> apply() async {
    if (_running) throw StateError('请先停止扫描');
    if (results.isEmpty) return 0;
    return _repo.db.transaction((db) async {
      final categories = await db.query('categories', columns: ['id', 'name']);
      final current = {for (final c in categories) c['id']: c['name']};
      final batch = db.batch();
      for (final result in results) {
        final old = result.txn;
        final target = result.accept ? result.proposed : result.original;
        if (current[old.categoryId] != result.original.name || current[target.id] != target.name) continue;
        // 不覆盖扫描期间编辑、删除、同步或已被另一轮处理的账单。
        batch.update('transactions', {
          'category_id': target.id,
          'class_source': result.accept ? ClassSource.ai.name : ClassSource.aiKept.name,
        }, where: 'sync_id = ? AND category_id = ? AND class_source = ? AND note = ? '
            'AND amount = ? AND occurred_at = ? AND origin = ?',
          whereArgs: [result._item.key, old.categoryId, old.classSource.name, old.note,
            old.amount, old.time.millisecondsSinceEpoch, old.origin.name]);
      }
      final updated = await batch.commit();
      return updated.where((n) => n == 1).length;
    });
  }
}
