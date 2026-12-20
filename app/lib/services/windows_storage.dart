import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider_windows/path_provider_windows.dart';

/// 只由便携包携带标记。路径始终相对 EXE，与从哪个工作目录启动无关。
Directory? portableDirectory(String executable) {
  final root = p.dirname(executable);
  if (!File(p.join(root, 'Finny.portable')).existsSync()) return null;
  return Directory(p.join(root, 'UserData'));
}

/// Windows 密钥库插件通过 path_provider 获取加密文件路径。
/// 只替换应用支持目录，文件选择器等仍使用 Windows 的标准路径。
class PortableWindowsPaths extends PathProviderWindows {
  PortableWindowsPaths(this.directory);

  final Directory directory;

  @override
  Future<String> getApplicationSupportPath() async => directory.path;

  static Future<void> activate(Directory directory) async {
    await directory.create(recursive: true);
    PathProviderPlatform.instance = PortableWindowsPaths(directory);
  }
}
