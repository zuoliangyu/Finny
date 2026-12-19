import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/period.dart';

class AppSettings {
  const AppSettings({
    this.startDay = 1,
    this.alertAt80 = true,
    this.alertDailyOver = true,
    this.rollover = false,
    this.aiBaseUrl = '',
    this.aiModel = '',
    this.aiKey = '',
    this.aiOnlyWhenLocalMisses = true,
  });

  final int startDay;
  final bool alertAt80;
  final bool alertDailyOver;
  final bool rollover;
  final String aiBaseUrl;
  final String aiModel;
  final String aiKey;
  final bool aiOnlyWhenLocalMisses;

  bool get aiConfigured =>
      aiBaseUrl.trim().isNotEmpty && aiModel.trim().isNotEmpty && aiKey.trim().isNotEmpty;

  AppSettings copyWith({
    int? startDay,
    bool? alertAt80,
    bool? alertDailyOver,
    bool? rollover,
    String? aiBaseUrl,
    String? aiModel,
    String? aiKey,
    bool? aiOnlyWhenLocalMisses,
  }) =>
      AppSettings(
        startDay: startDay ?? this.startDay,
        alertAt80: alertAt80 ?? this.alertAt80,
        alertDailyOver: alertDailyOver ?? this.alertDailyOver,
        rollover: rollover ?? this.rollover,
        aiBaseUrl: aiBaseUrl ?? this.aiBaseUrl,
        aiModel: aiModel ?? this.aiModel,
        aiKey: aiKey ?? this.aiKey,
        aiOnlyWhenLocalMisses: aiOnlyWhenLocalMisses ?? this.aiOnlyWhenLocalMisses,
      );
}

abstract class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

/// 普通设置存 SharedPreferences，API Key 存系统密钥库（Windows 为 DPAPI）。
class DeviceSettingsStore implements SettingsStore {
  static const _secure = FlutterSecureStorage();
  static const _keyApiKey = 'ai_api_key';

  @override
  Future<AppSettings> load() async {
    final p = await SharedPreferences.getInstance();
    String key = '';
    try {
      key = await _secure.read(key: _keyApiKey) ?? '';
    } catch (_) {
      key = '';
    }
    return AppSettings(
      startDay: Period.clampStartDay(p.getInt('start_day') ?? 1),
      alertAt80: p.getBool('alert_80') ?? true,
      alertDailyOver: p.getBool('alert_daily') ?? true,
      rollover: p.getBool('rollover') ?? false,
      aiBaseUrl: p.getString('ai_base_url') ?? '',
      aiModel: p.getString('ai_model') ?? '',
      aiKey: key,
      aiOnlyWhenLocalMisses: p.getBool('ai_only_fallback') ?? true,
    );
  }

  @override
  Future<void> save(AppSettings s) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('start_day', s.startDay);
    await p.setBool('alert_80', s.alertAt80);
    await p.setBool('alert_daily', s.alertDailyOver);
    await p.setBool('rollover', s.rollover);
    await p.setString('ai_base_url', s.aiBaseUrl.trim());
    await p.setString('ai_model', s.aiModel.trim());
    await p.setBool('ai_only_fallback', s.aiOnlyWhenLocalMisses);
    if (s.aiKey.trim().isEmpty) {
      await _secure.delete(key: _keyApiKey);
    } else {
      await _secure.write(key: _keyApiKey, value: s.aiKey.trim());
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
}
