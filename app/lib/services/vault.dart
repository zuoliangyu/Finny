import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 本机系统密钥库：Windows DPAPI、Android Keystore、iOS 和 macOS 钥匙串、Linux Secret Service。
const vault = FlutterSecureStorage(
  // 插件默认在解密失败时直接删除内容并当作没有配置。改为报错，由用户决定是否清除。
  aOptions: AndroidOptions(resetOnError: false),
  // 不随系统备份迁移到新设备。同步据此判断账本是不是从别处复制来的。
  iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  mOptions: MacOsOptions(
    // 数据保护钥匙串需要付费开发者账号的描述文件，改用登录钥匙串。
    usesDataProtectionKeychain: false,
    // 登录钥匙串由所有应用共用，开发版和正式版要用不同的名称。
    accountName: kReleaseMode ? 'com.finny.finny' : 'com.finny.finny.dev',
  ),
);

/// Android 密钥永久失效后，普通的读写和删除都会失败，只有允许重置才能换新密钥。
/// 会清除全部 AI 配置和同步凭据，只在用户确认后调用。
Future<void> resetVault() => vault.deleteAll(aOptions: const AndroidOptions(resetOnError: true));
