import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 同步凭据只保存在系统密钥库，不参与账本导出。
class SyncConfig {
  const SyncConfig({
    required this.endpoint,
    required this.username,
    required this.password,
    required this.passphrase,
    required this.autoSync,
  });

  static const jianguoyun = 'https://dav.jianguoyun.com/dav/';
  static const _key = 'webdav_sync_config';
  static const _secure = FlutterSecureStorage();

  final String endpoint;
  final String username;
  final String password;
  final String passphrase;
  final bool autoSync;

  String? get validationError {
    final url = Uri.tryParse(endpoint);
    if (url == null ||
        url.scheme != 'https' ||
        url.host.isEmpty ||
        url.port < 1 ||
        url.port > 65535 ||
        url.userInfo.isNotEmpty ||
        url.hasQuery ||
        url.hasFragment ||
        RegExp(r'[\s\\]').hasMatch(endpoint)) {
      return '请填写 HTTPS 目录地址，地址中不要包含账号、密码或查询参数';
    }
    if (username.trim().isEmpty || username.contains(':')) return '请填写有效的 WebDAV 账号';
    if (password.trim().isEmpty) return '请填写应用密码';
    if (passphrase.trim().runes.length < 12) return '同步加密口令至少需要 12 个字符';
    return null;
  }

  Future<void> save() async {
    final error = validationError;
    if (error != null) throw FormatException(error);
    await _secure.write(
      key: _key,
      value: jsonEncode({
        'endpoint': endpoint,
        'username': username,
        'password': password,
        'passphrase': passphrase,
        'autoSync': autoSync,
      }),
    );
  }

  static Future<SyncConfig?> load() async {
    final raw = await _secure.read(key: _key);
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      final config = SyncConfig(
        endpoint: data['endpoint'] as String,
        username: data['username'] as String,
        password: data['password'] as String,
        passphrase: data['passphrase'] as String,
        autoSync: data['autoSync'] as bool,
      );
      if (config.validationError == null) return config;
    } catch (_) {
      // JSON 解析异常可能包含原始凭据，不向调用方透传。
    }
    throw const FormatException('同步配置无效');
  }

  static Future<void> clear() => _secure.delete(key: _key);

  /// 便携目录复制到另一台电脑后，密钥库不会跟过去。
  /// 账本里的设备号在这里找不到，说明这是副本，要换新的设备号，避免两台电脑写同一个云端文件。
  static Future<bool> ownsDevice(String id) async =>
      await _secure.read(key: 'sync_device_$id') != null ||
      // 旧版没有登记设备号，凭据还在就是原来的设备。
      await _secure.read(key: _key) != null;

  static Future<void> rememberDevice(String id) => _secure.write(key: 'sync_device_$id', value: '1');
}
