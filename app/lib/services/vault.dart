import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 本机系统密钥库：Windows DPAPI、Android Keystore、iOS 和 macOS 钥匙串、Linux Secret Service。
const vault = FlutterSecureStorage(
  // 不随系统备份迁移到新设备。同步据此判断账本是不是从别处复制来的。
  iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
  mOptions: MacOsOptions(
    // 数据保护钥匙串需要付费开发者账号的描述文件，改用登录钥匙串。
    usesDataProtectionKeychain: false,
    // 登录钥匙串由所有应用共用，开发版和正式版要用不同的名称。
    accountName: kReleaseMode ? 'com.finny.finny' : 'com.finny.finny.dev',
  ),
);
