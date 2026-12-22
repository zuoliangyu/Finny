part of 'sync_controller.dart';

typedef _Row = Map<String, dynamic>;
typedef _Heads = Map<String, _Version>;

// 每条记录独立记录各设备见过的修订号。缺失的设备计为 0，不依赖设备时钟。
class _Version {
  const _Version(this.clock, this.data);
  final Map<String, int> clock;
  final _Row? data; // null 表示删除或跳过某期扣款

  factory _Version.parse(_Row json) {
    final clock = Map<String, int>.from(json['v'] as Map);
    if (!json.containsKey('d') || clock.values.any((n) => n <= 0) ||
        clock.keys.any((k) => !_devicePattern.hasMatch(k))) {
      throw const FormatException();
    }
    return _Version(clock, json['d'] as _Row?);
  }

  _Row toJson() => {'v': clock, 'd': data};

  _Version edit(String device, _Row? next) =>
      _Version({...clock, device: (clock[device] ?? 0) + 1}, next);

  bool covers(_Version other) =>
      other.clock.entries.every((e) => (clock[e.key] ?? 0) >= e.value);

  _Version join(_Version other) {
    final combined = {...clock};
    for (final e in other.clock.entries) {
      if ((combined[e.key] ?? 0) < e.value) combined[e.key] = e.value;
    }
    return _Version(combined, data);
  }
}

final _devicePattern = RegExp(r'^[0-9a-f]{32}$');

_Heads _decodeHeads(_Row raw) {
  final heads = raw.map((key, v) => MapEntry(key, _Version.parse(v as _Row)));
  if (heads['p:budget']?.data == null || heads['c:seed:fallback']?.data == null ||
      heads.keys.any((key) => !RegExp(r'^(?:[ctsb]:.+|p:budget)$').hasMatch(key))) {
    throw const FormatException();
  }
  return heads;
}

Map<String, _Row> _active(_Heads heads) => {
  for (final e in heads.entries)
    if (e.value.data != null) e.key: e.value.data!,
};

int _count(_Heads heads) =>
    heads.entries.where((e) => e.key.startsWith('t:') && e.value.data != null).length;

_Heads _changes(_Heads base, Map<String, _Row> current, String device, Set<String> skipped) {
  final result = <String, _Version>{};
  for (final key in {...base.keys, ...current.keys, ...skipped}) {
    final old = base[key];
    final row = current[key];
    if (old != null && mapEquals(old.data, row)) {
      result[key] = old;
    } else if (old == null && row != null && isPresetRecord(key, row)) {
      result[key] = _Version({}, row);
    } else {
      result[key] = (old ?? const _Version({}, null)).edit(device, row);
    }
  }
  return result;
}

String _describe(_Row? row, Map<String, String> names) {
  if (row == null) return '已删除或跳过本期';
  final id = row['category_id'];
  return [
    if (row['name'] != null) row['name'],
    if (row['note'] != null && row['note'] != '') row['note'],
    if (id != null) names[id] ?? '其他',
    if (row['amount'] != null) '¥${formatYuan(row['amount'] as int)}',
    if (row['amount_cents'] != null) '${row['currency']} ${formatYuan(row['amount_cents'] as int)}',
    if (row['occurred_at'] != null)
      DateTime.fromMillisecondsSinceEpoch(row['occurred_at'] as int).toString().split('.').first,
    for (final (field, label) in const [('start_date', '首次'), ('next_due', '下次')])
      if (row[field] case final int key)
        if (parseDayKey(key) case final day?) '$label ${day.year}/${day.month}/${day.day}',
    if (row['status'] != null) ...[
      switch (SubStatus.parse(row['status'] as String)) {
        SubStatus.active => '订阅中', SubStatus.paused => '已暂停', SubStatus.cancelled => '已停用',
      },
      '每 ${row['cycle_every']} ${CycleUnit.parse(row['cycle_unit'] as String).label}',
    ],
    if (row['startDay'] != null) '每月 ${row['startDay']} 日起 · ${row['rollover'] ? '顺延' : '不顺延'}',
  ].join(' · ');
}

class SyncConflict {
  SyncConflict._(this.key, this._a, this._b, Map<String, String> names, {required this.hasOwn}) {
    local = _describe(_a.data, names);
    remote = _describe(_b.data, names);
    if (local == remote) {
      // 名称相同但分类关键词、图标或预算提醒等不同。
      final fields = {...?_a.data?.keys, ...?_b.data?.keys}
          .where((k) => _a.data?[k] != _b.data?[k]);
      for (final k in fields) {
        local += ' · $k ${_a.data?[k]}';
        remote += ' · $k ${_b.data?[k]}';
      }
    }
  }
  final String key;

  /// [local] 是否就是这台设备上的内容。两个版本也可能都来自其他设备。
  final bool hasOwn;
  final _Version _a, _b;
  late String local, remote;
  String get title => switch (key[0]) {
    'c' => '分类变更',
    'b' => '${key.split(':').last} 预算',
    's' => '订阅变更',
    'p' => '预算设置',
    _ => key.startsWith('t:charge:') ? '同一期订阅扣款' : '账单变更',
  };
}

class _Merge {
  final _Heads heads = {};
  final conflicts = <SyncConflict>[];

  _Merge(_Heads local, List<_Heads> peers) {
    final all = [local, ...peers];
    final names = <String, String>{
      for (final records in all)
        for (final e in records.entries)
          if (e.key.startsWith('c:') && e.value.data != null)
            e.key.substring(2): e.value.data!['name'] as String,
    };
    for (final key in all.expand((m) => m.keys).toSet()) {
      final candidates = [for (final m in all) if (m[key] != null) m[key]!];
      final newest = candidates.where((v) => !candidates.any((w) =>
          w.covers(v) && !v.covers(w)));
      final versions = <_Version>[];
      for (final v in newest) {
        final i = versions.indexWhere((w) => mapEquals(v.data, w.data));
        if (i < 0) {
          versions.add(v);
        } else {
          versions[i] = versions[i].join(v);
        }
      }
      if (versions.length > 2) {
        throw const SyncTransportException('同一记录有三个以上并发版本，请先在其他设备核对，未自动覆盖');
      }
      heads[key] = versions.first;
      if (versions.length == 2) {
        conflicts.add(SyncConflict._(key, versions.first, versions.last, names,
            hasOwn: local[key] != null && mapEquals(local[key]!.data, versions.first.data)));
      }
    }
  }

  _Heads resolve(String device, Map<String, bool> choices) {
    final result = {...heads};
    for (final c in conflicts) {
      final useLocal = choices[c.key];
      if (useLocal == null) throw const SyncTransportException('请先逐项确认冲突');
      result[c.key] = c._a.join(c._b).edit(device, (useLocal ? c._a : c._b).data);
    }
    return result;
  }
}
