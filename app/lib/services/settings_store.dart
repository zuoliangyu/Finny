import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:finny/core/period.dart';
import 'package:finny/services/ai/ai_client.dart';

class AppSettings {
  const AppSettings({
    this.startDay = 1,
    this.alertAt80 = true,
    this.alertDailyOver = true,
    this.rollover = false,
    this.aiProfiles = const [],
    this.activeAiId = '',
    this.aiOnlyWhenLocalMisses = true,
    this.vaultUnavailable = false,
  });

  final int startDay;
  final bool alertAt80;
  final bool alertDailyOver;
  final bool rollover;
  final List<AiConfig> aiProfiles;
  final String activeAiId;
  final bool aiOnlyWhenLocalMisses;

  /// 密钥库读取失败，此时的空配置不代表用户没有配置过。
  final bool vaultUnavailable;

  AiConfig? get activeAi => aiProfiles.where((c) => c.id == activeAiId).firstOrNull;
  bool get aiConfigured => activeAi?.isComplete == true;

  AppSettings saveProfile(AiConfig profile) {
    final updated = [...aiProfiles];
    final index = updated.indexWhere((c) => c.id == profile.id);
    if (index < 0) {
      updated.add(profile);
    } else {
      updated[index] = profile;
    }
    return copyWith(
      aiProfiles: List.unmodifiable(updated),
      activeAiId: aiProfiles.isEmpty ? profile.id : activeAiId,
    );
  }

  AppSettings removeProfile(String id) => copyWith(
    aiProfiles: aiProfiles.where((c) => c.id != id).toList(growable: false),
    activeAiId: id == activeAiId ? '' : activeAiId,
  );

  AppSettings copyWith({
    int? startDay,
    bool? alertAt80,
    bool? alertDailyOver,
    bool? rollover,
    List<AiConfig>? aiProfiles,
    String? activeAiId,
    bool? aiOnlyWhenLocalMisses,
  }) =>
      AppSettings(
        startDay: startDay ?? this.startDay,
        alertAt80: alertAt80 ?? this.alertAt80,
        alertDailyOver: alertDailyOver ?? this.alertDailyOver,
        rollover: rollover ?? this.rollover,
        aiProfiles: aiProfiles ?? this.aiProfiles,
        activeAiId: activeAiId ?? this.activeAiId,
        aiOnlyWhenLocalMisses: aiOnlyWhenLocalMisses ?? this.aiOnlyWhenLocalMisses,
        vaultUnavailable: vaultUnavailable,
      );
}

abstract class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
  Future<void> saveBudget(AppSettings settings);
}

/// 开发版与便携版将非敏感设置存入独立 JSON。密钥始终交给系统安全存储。
class DeviceSettingsStore implements SettingsStore {
  DeviceSettingsStore({this.settingsFile});

  final File? settingsFile;
  static const _secure = FlutterSecureStorage();
  static const _legacyKey = 'ai_api_key';
  static const _profilesKey = 'ai_profiles_v1';
  bool _vaultUnavailable = false;

  Future<Map<String, dynamic>> _readFile(File file) async {
    if (!await file.exists()) return {};
    final content = jsonDecode(await file.readAsString());
    if (content is! Map<String, dynamic>) throw const FormatException('无效的设置文件');
    return content;
  }

  Future<void> _writeFile(File file, AppSettings s, {required bool budgetOnly}) async {
    final previous = budgetOnly || _vaultUnavailable ? await _readFile(file) : const <String, dynamic>{};
    final values = {
      ...previous,
      'start_day': s.startDay,
      'alert_80': s.alertAt80,
      'alert_daily': s.alertDailyOver,
      'rollover': s.rollover,
      if (!budgetOnly) ...{
        'ai_only_fallback': s.aiOnlyWhenLocalMisses,
      },
    };
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(values), flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<AppSettings> load() async {
    final file = settingsFile;
    final prefs = file == null ? await SharedPreferences.getInstance() : null;
    final values = file == null ? null : await _readFile(file);
    T? read<T>(String key) {
      final value = prefs == null ? values![key] : prefs.get(key);
      if (value != null && value is! T) throw FormatException('无效的设置项 $key');
      return value as T?;
    }
    var activeId = '';
    var profiles = const <AiConfig>[];
    try {
      final raw = await _secure.read(key: _profilesKey);
      if (raw != null) {
        final stored = jsonDecode(raw) as Map;
        activeId = stored['active'] as String;
        profiles = (stored['profiles'] as List).map((p) => AiConfig(
          id: p['id'] as String, name: p['name'] as String, presetId: p['preset'] as String,
          baseUrl: p['url'] as String, model: p['model'] as String, apiKey: p['key'] as String,
          scanConcurrency: p['scanConcurrency'] is int ? p['scanConcurrency'] as int : null,
          scanBatchSize: p['scanBatchSize'] is int ? p['scanBatchSize'] as int : null,
          scanTimeoutSeconds: p['scanTimeoutSeconds'] is int ? p['scanTimeoutSeconds'] as int : null,
        )).toList(growable: false);
      } else {
        // 首次读取旧版单配置，不在启动时改写用户的密钥库。
        final url = read<String>('ai_base_url') ?? '';
        final model = read<String>('ai_model') ?? '';
        final key = await _secure.read(key: _legacyKey) ?? '';
        if (url.isNotEmpty || model.isNotEmpty || key.isNotEmpty) {
          final old = AiConfig(baseUrl: url, model: model, apiKey: key);
          profiles = [old];
          activeId = old.id;
        }
      }
      _vaultUnavailable = false;
    } catch (_) {
      // 不让一次读取失败导致下次保存预算时清空原有配置。
      _vaultUnavailable = true;
    }
    return AppSettings(
      startDay: Period.clampStartDay(read<int>('start_day') ?? 1),
      alertAt80: read<bool>('alert_80') ?? true,
      alertDailyOver: read<bool>('alert_daily') ?? true,
      rollover: read<bool>('rollover') ?? false,
      aiProfiles: profiles,
      activeAiId: activeId,
      aiOnlyWhenLocalMisses: read<bool>('ai_only_fallback') ?? true,
      vaultUnavailable: _vaultUnavailable,
    );
  }

  @override
  Future<void> saveBudget(AppSettings s) async {
    final file = settingsFile;
    if (file != null) return _writeFile(file, s, budgetOnly: true);
    final p = await SharedPreferences.getInstance();
    if (!await p.setInt('start_day', s.startDay) ||
        !await p.setBool('alert_80', s.alertAt80) ||
        !await p.setBool('alert_daily', s.alertDailyOver) ||
        !await p.setBool('rollover', s.rollover)) {
      throw StateError('无法保存预算偏好');
    }
  }

  @override
  Future<void> save(AppSettings s) async {
    if (_vaultUnavailable && s.aiProfiles.isNotEmpty) {
      throw StateError('无法读取已有 AI 配置，请重启后再试');
    }
    // 地址、Key 和当前选择一起保存，避免切换时将旧密钥配给新地址。
    if (!_vaultUnavailable) {
      await _secure.write(key: _profilesKey, value: jsonEncode({
        'active': s.activeAiId,
        'profiles': [
          for (final c in s.aiProfiles)
            {'id': c.id, 'name': c.name, 'preset': c.presetId, 'url': c.baseUrl,
              'model': c.model, 'key': c.apiKey,
              'scanConcurrency': c.scanConcurrency, 'scanBatchSize': c.scanBatchSize,
              'scanTimeoutSeconds': c.scanTimeoutSeconds},
        ],
      }));
      await _secure.delete(key: _legacyKey);
    }
    final file = settingsFile;
    if (file != null) {
      await _writeFile(file, s, budgetOnly: false);
    } else {
      await saveBudget(s);
      final p = await SharedPreferences.getInstance();
      if (!_vaultUnavailable) {
        await p.remove('ai_base_url');
        await p.remove('ai_model');
      }
      await p.setBool('ai_only_fallback', s.aiOnlyWhenLocalMisses);
    }
  }
}

/// 测试用的内存实现。
class MemorySettingsStore implements SettingsStore {
  MemorySettingsStore([this.value = const AppSettings()]);
  AppSettings value;

  @override
  Future<AppSettings> load() async => value;

  @override
  Future<void> save(AppSettings settings) async => value = settings;

  @override
  Future<void> saveBudget(AppSettings settings) async {
    value = value.copyWith(
      startDay: settings.startDay,
      alertAt80: settings.alertAt80,
      alertDailyOver: settings.alertDailyOver,
      rollover: settings.rollover,
    );
  }
}
