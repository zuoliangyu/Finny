import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show ChangeNotifier, kReleaseMode, mapEquals;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:finny/core/money.dart';
import 'package:finny/core/period.dart';
import 'package:finny/data/database.dart';
import 'package:finny/data/subscription_model.dart';
import 'package:finny/state/app_state.dart';
import 'package:finny/services/backup/backup_service.dart';
import 'package:finny/services/sync/sync_config.dart';
import 'package:finny/services/sync/sync_projection.dart';
import 'package:finny/services/sync/sync_transport.dart';

part 'sync_merge.dart';

class SyncPreview {
  SyncPreview._(this._config, this._transport, this._snapshot, this._oldState, this._base,
      this._device, this._peers, this._own, this._merge, this.localCount, this.remoteCount,
      this._release);
  final SyncConfig _config;
  final SyncTransport _transport;
  final Uint8List _snapshot;
  final String? _oldState;
  final _Heads _base;
  final String _device;
  final List<String> _peers;
  final _Heads? _own;
  final _Merge _merge;
  final int localCount, remoteCount;
  int get mergedCount => _count(_merge.heads);
  int countWith(Map<String, bool> choices) {
    var count = mergedCount;
    for (final c in conflicts) {
      if (choices[c.key] != false || !c.key.startsWith('t:')) continue;
      if (c._a.data == null) count++;
      if (c._b.data == null) count--;
    }
    return count;
  }
  List<SyncConflict> get conflicts => _merge.conflicts;
  final void Function() _release;
  bool _closed = false;

  void close() {
    if (_closed) return;
    _closed = true;
    _transport.close();
    _release();
  }
}

String _scope(SyncConfig c) => sha256.convert(utf8.encode(jsonEncode([
  c.endpoint.replaceFirst(RegExp(r'/+$'), ''), c.username,
]))).toString();

bool _sameVersion(_Version? a, _Version b) =>
    a != null && mapEquals(a.clock, b.clock) && mapEquals(a.data, b.data);

bool _same(_Heads? a, _Heads b) => a != null && a.length == b.length &&
    b.entries.every((e) => _sameVersion(a[e.key], e.value));

/// 每台设备独写自己的加密文件。SQLite 保留上一次合并的版本，离线期间
/// 新增、编辑和缺失的行分别转成独立变更，断网或退出不会丢失待同步项。
class SyncController extends ChangeNotifier {
  SyncController(this._state, {SyncTransport Function(SyncConfig)? transport,
      BackupService? backup}) : _make = transport ?? _open,
      _backup = backup ?? BackupService(_state);

  static SyncTransport _open(SyncConfig c) => WebDavTransport(
    development: !kReleaseMode,
    endpoint: c.endpoint, username: c.username, password: c.password, passphrase: c.passphrase,
  );

  final AppState _state;
  final BackupService _backup;
  final SyncTransport Function(SyncConfig) _make;
  Database get _db => _state.repo.db;
  SyncConfig? _config;
  bool get connected => _config != null;
  bool busy = false;
  String status = '';

  /// 自动同步遇到冲突或失败，需要用户处理。首页和设置据此显示提示。
  bool needsAttention = false;
  DateTime? lastSuccess;
  bool _disposed = false, _started = false, _foreground = true, _reviewing = false;
  Timer? _debounce, _periodic;
  SyncPreview? _pending;

  /// 云端文件格式。2 起订阅日期不带时区，仍可读取 1，旧程序会拒绝读取 2。
  static const _fileVersion = 2;

  /// 上次同步完成时的账本改动计数。切换月份等不改账本的刷新不触发同步。
  Object? _synced;

  Future<Object> _fingerprint() async {
    final s = _state.settings;
    final changes = (await _db.rawQuery('SELECT total_changes() AS n')).single['n'];
    return (changes, s.startDay, s.rollover, s.alertAt80, s.alertDailyOver);
  }

  /// 不含逐条版本的同步进度。每次写入都会改变 revision，可用来判断预览是否过期。
  Future<String?> _baseline(DatabaseExecutor db) async {
    final rows = await db.query('sync_state', where: 'id = 1');
    return rows.isEmpty ? null : rows.single['document'] as String;
  }

  void _show(String message) {
    status = message;
    if (!_disposed) notifyListeners();
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    _state.addListener(_changed);
    try {
      final c = await SyncConfig.load();
      if (_disposed || c == null) return;
      _config = c;
      final raw = await _baseline(_db);
      if (raw == null || _disposed) return;
      final saved = jsonDecode(raw);
      if (saved['scope'] != _scope(c)) return;
      if (saved['success'] != null) {
        lastSuccess = DateTime.fromMillisecondsSinceEpoch(saved['success'] as int);
      }
      _schedule();
    } catch (_) {
      // 从没连接过的不提醒，Linux 上没有密钥库服务也能正常记账。
      final connectedBefore = await _baseline(_db).then((row) => row != null, onError: (_) => true);
      if (_disposed || !connectedBefore) return;
      needsAttention = true;
      _show('无法读取本机同步配置，请检查密钥库和账本');
    }
  }

  void pause() {
    _foreground = false;
    _debounce?.cancel();
    _periodic?.cancel();
  }

  void resume() {
    _foreground = true;
    _schedule();
  }

  void _schedule() {
    _debounce?.cancel();
    _periodic?.cancel();
    if (_disposed || !_foreground || _config?.autoSync != true) return;
    _debounce = Timer(const Duration(seconds: 2), _auto);
    _periodic = Timer.periodic(const Duration(minutes: 5), (_) => _auto());
  }

  void _changed() {
    if (!_foreground || busy || _config?.autoSync != true) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 15), () async {
      if (_disposed || await _fingerprint() == _synced) return;
      await _auto();
    });
  }

  Future<void> _auto() async {
    final config = _config;
    if (_disposed || !_foreground || busy || _reviewing || config == null || !config.autoSync) return;
    try {
      final plan = await preview(config, automatic: true);
      if (_disposed || !_foreground || plan.conflicts.isNotEmpty) {
        plan.close();
        if (plan.conflicts.isNotEmpty) {
          needsAttention = true;
          _show('有 ${plan.conflicts.length} 项冲突，请手动预览同步');
        }
        return;
      }
      await confirm(plan, const {});
    } catch (_) {
      // 手动和自动操作共用错误提示；下一次前台同步从已持久化的进度继续。
      needsAttention = true;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> setAutoSync(bool enabled) async {
    final c = _config ?? await SyncConfig.load();
    if (c == null || busy || _reviewing) return;
    final updated = SyncConfig(endpoint: c.endpoint, username: c.username,
        password: c.password, passphrase: c.passphrase, autoSync: enabled);
    await updated.save();
    _config = updated;
    _schedule();
    _show(enabled ? '已开启自动同步' : '已关闭自动同步');
  }

  Future<void> disconnect() async {
    if (busy || _reviewing) return;
    await SyncConfig.clear();
    _config = null;
    needsAttention = false;
    lastSuccess = null;
    _schedule();
    _show('已断开同步，本机和云端账本保留');
  }

  String _error(Object error) {
    if (error is SyncTransportException) return error.message;
    if (error is FormatException || error is TypeError) return '同步文件格式异常，请检查来源和版本';
    if (error is StateError) return '预览期间账本已改变，请重新预览';
    return '同步失败，请检查网络、存储空间及密钥库后重试';
  }

  Future<SyncPreview> preview(SyncConfig config, {bool automatic = false}) async {
    if (busy || _reviewing || _disposed) throw StateError('同步进行中');
    busy = true;
    _show('正在核对账本…');
    SyncTransport? transport;
    try {
      if (config.validationError != null) throw SyncTransportException(config.validationError!);
      final (old, stored) = await _db.transaction((txn) async => (
            await _baseline(txn),
            {
              for (final row in await txn.query('sync_rows'))
                row['key'] as String: jsonDecode(row['version'] as String),
            },
          ));
      final progress = old == null ? null : jsonDecode(old) as _Row;
      final saved = progress?['scope'] == _scope(config) ? progress : null;
      if (automatic && saved == null) {
        throw const SyncTransportException('请先手动预览并确认连接');
      }
      final known = saved?['device'] as String?;
      final device = known != null && await SyncConfig.ownsDevice(known) ? known :
          (await _db.rawQuery('SELECT lower(hex(randomblob(16))) AS uuid')).single['uuid'] as String;
      final base = saved == null ? <String, _Version>{} : _decodeHeads(stored);
      transport = _make(config);
      final names = await transport.list();
      if (saved != null && !names.toSet().containsAll((saved['files'] as List).cast<String>())) {
        throw const SyncTransportException('云端缺少此前同步过的文件，已停止合并，请检查网盘目录');
      }
      final sources = <_Heads>[];
      _Heads? own;
      for (final name in names) {
        final doc = await transport.read(name);
        final version = doc['version'];
        if (version is int && version > _fileVersion) {
          throw const SyncTransportException('其他设备使用了更新的版本，请先升级这台设备上的 Finny');
        }
        if (version is! int || version < 1 || '${doc['device']}.json' != name) throw const FormatException();
        final rows = doc['rows'] as _Row;
        if (version == 1) {
          for (final MapEntry(:key, :value) in rows.entries) {
            if (key.startsWith('s:') && value['d'] != null) upgradeSubscriptionDates(value['d'] as _Row);
          }
        }
        final remote = _decodeHeads(rows);
        if (name == '$device.json') own = remote;
        sources.add(remote);
      }
      final bytes = await _backup.export();
      final original = jsonDecode(utf8.decode(bytes)) as _Row;
      final local = projectLedger(original);
      final skipped = (await _db.query('skipped_charges')).map((r) => 't:${r['sync_id']}').toSet();
      final changes = _changes(base, local, device, skipped);
      final merge = _Merge(changes, sources);
      final remote = _Merge({}, sources);
      // 预览前校验远端数据，不接受缺列、悬空的兜底分类等无效状态。
      for (final rows in sources) {
        materializeLedger(original, _active(rows));
      }
      if (_disposed) throw StateError('已退出');
      _reviewing = true;
      final plan = SyncPreview._(config, transport, bytes, old, base, device, names, own, merge,
          _count(changes), _count(remote.heads), () {
            _reviewing = false;
            _pending = null;
            if (!busy && !_disposed) _show('');
          });
      _pending = plan;
      return plan;
    } catch (e) {
      transport?.close();
      status = _error(e);
      rethrow;
    } finally {
      busy = false;
      _show(_reviewing ? '请核对合并结果' : status);
    }
  }

  Future<void> confirm(SyncPreview plan, Map<String, bool> choices) async {
    if (_disposed || busy || _pending != plan || plan._closed) throw StateError('预览无效');
    busy = true;
    _show('正在合并…');
    var applied = false;
    try {
      final device = plan._device;
      final resolved = plan._merge.resolve(device, choices);
      final original = jsonDecode(utf8.decode(plan._snapshot)) as _Row;
      final doc = materializeLedger(original, _active(resolved));
      final merged = jsonEncode(original) == jsonEncode(doc)
          ? null : await _backup.preview(utf8.encode(jsonEncode(doc)));
      final heads = _changes(resolved, projectLedger(doc), device, const {});
      final ownFile = '$device.json';
      final revision = plan._oldState == null ? 0 : (jsonDecode(plan._oldState)['revision'] as int? ?? 0) + 1;
      final metadata = <String, dynamic>{
        'scope': _scope(plan._config), 'device': device, 'revision': revision,
        'files': plan._peers, 'success': lastSuccess?.millisecondsSinceEpoch,
      };
      Future<void> save(DatabaseExecutor db) async {
        await db.insert('sync_state', {'id': 1, 'document': jsonEncode(metadata)},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await SyncConfig.rememberDevice(device);
      // 版本和账本同一事务落地。上传失败时下次比较本机与自己的云端文件即可重试。
      await _backup.applySync(plan._snapshot, merged, (txn) async {
        if (await _baseline(txn) != plan._oldState) throw StateError('预览失效');
        await save(txn);
        // 只写有变化的行，账单多时不必整份重写。
        final batch = txn.batch();
        if (plan._base.isEmpty) batch.delete('sync_rows');
        for (final key in plan._base.keys) {
          if (!heads.containsKey(key)) batch.delete('sync_rows', where: 'key = ?', whereArgs: [key]);
        }
        for (final MapEntry(:key, :value) in heads.entries) {
          if (_sameVersion(plan._base[key], value)) continue;
          batch.insert('sync_rows', {'key': key, 'version': jsonEncode(value)},
              conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
        await txn.delete('skipped_charges');
      });
      applied = true;
      final merging = await _fingerprint();
      if (!_same(plan._own, heads)) {
        await plan._transport.write(ownFile, {'version': _fileVersion, 'device': device, 'rows': heads});
      }
      if (_config != plan._config) {
        await plan._config.save();
        _config = plan._config;
        _schedule();
      }
      final now = _state.clock();
      metadata['success'] = now.millisecondsSinceEpoch;
      metadata['files'] = {...plan._peers, ownFile}.toList();
      // 上传期间又记了账的，留给下一次同步。
      final unchanged = await _fingerprint() == merging;
      await save(_db);
      _synced = unchanged ? await _fingerprint() : null;
      lastSuccess = now;
      needsAttention = false;
      status = '同步完成，共 ${_count(heads)} 笔账单';
    } catch (e) {
      status = '${applied ? '本机已合并，需重新同步。' : ''}${_error(e)}';
      rethrow;
    } finally {
      plan.close();
      busy = false;
      _show(status);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (_started) _state.removeListener(_changed);
    pause();
    _pending?.close();
    super.dispose();
  }
}
