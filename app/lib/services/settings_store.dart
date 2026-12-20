import 'dart:convert';
import 'dart:io';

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
  Future<void> saveBudget(AppSettings settings);
}

/// 便携版将非敏感设置存入独立 JSON。密钥始终交给系统安全存储。
class DeviceSettingsStore implements SettingsStore {
  DeviceSettingsStore({this.portableFile});

  final File? portableFile;
  static const _secure = FlutterSecureStorage();
  static const _keyApiKey = 'ai_api_key';

  Future<Map<String, dynamic>> _readPortable(File file) async {
    if (!await file.exists()) return {};
    final content = jsonDecode(await file.readAsString());
    if (content is! Map<String, dynamic>) throw const FormatException('无效的设置文件');
    return content;
  }

  Future<void> _writePortable(File file, AppSettings s, {required bool budgetOnly}) async {
    final previous = budgetOnly ? await _readPortable(file) : const <String, dynamic>{};
    final values = {
      ...previous,
      'start_day': s.startDay,
      'alert_80': s.alertAt80,
      'alert_daily': s.alertDailyOver,
      'rollover': s.rollover,
      if (!budgetOnly) ...{
        'ai_base_url': s.aiBaseUrl.trim(),
        'ai_model': s.aiModel.trim(),
        'ai_only_fallback': s.aiOnlyWhenLocalMisses,
      },
    };
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(values), flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<AppSettings> load() async {
    final file = portableFile;
    final prefs = file == null ? await SharedPreferences.getInstance() : null;
    final values = file == null ? null : await _readPortable(file);
    T? read<T>(String key) {
      final value = prefs == null ? values![key] : prefs.get(key);
      if (value != null && value is! T) throw FormatException('无效的设置项 $key');
      return value as T?;
    }
    String key = '';
    try {
      key = await _secure.read(key: _keyApiKey) ?? '';
    } catch (_) {
      key = '';
    }
    return AppSettings(
      startDay: Period.clampStartDay(read<int>('start_day') ?? 1),
      alertAt80: read<bool>('alert_80') ?? true,
      alertDailyOver: read<bool>('alert_daily') ?? true,
      rollover: read<bool>('rollover') ?? false,
      aiBaseUrl: read<String>('ai_base_url') ?? '',
      aiModel: read<String>('ai_model') ?? '',
      aiKey: key,
      aiOnlyWhenLocalMisses: read<bool>('ai_only_fallback') ?? true,
    );
  }

  @override
  Future<void> saveBudget(AppSettings s) async {
    final file = portableFile;
    if (file != null) return _writePortable(file, s, budgetOnly: true);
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
    final file = portableFile;
    if (file != null) {
      await _writePortable(file, s, budgetOnly: false);
    } else {
      await saveBudget(s);
      final p = await SharedPreferences.getInstance();
      await p.setString('ai_base_url', s.aiBaseUrl.trim());
      await p.setString('ai_model', s.aiModel.trim());
      await p.setBool('ai_only_fallback', s.aiOnlyWhenLocalMisses);
    }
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
