import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:path_provider_windows/path_provider_windows.dart';

/// 仅安装版返回 null，使用 Windows 的标准应用目录。开发版优先于便携标记。
Directory? windowsDataDirectory(String executable, {required bool development, String? localAppData}) {
  if (development) {
    if (localAppData == null || !p.isAbsolute(localAppData)) {
      throw const FileSystemException('无法确定开发版数据目录');
    }
    return Directory(p.join(localAppData, 'Finny-Dev'));
  }
  final root = p.dirname(executable);
  if (!File(p.join(root, 'Finny.portable')).existsSync()) return null;
  return Directory(p.join(root, 'UserData'));
}

/// Windows 密钥库插件通过 path_provider 获取加密文件路径。
/// 只替换应用支持目录，文件选择器等仍使用 Windows 的标准路径。
class IsolatedWindowsPaths extends PathProviderWindows {
  IsolatedWindowsPaths(this.directory);

  final Directory directory;

  @override
  Future<String> getApplicationSupportPath() async => directory.path;

  static Future<void> activate(Directory directory) async {
    if (await FileSystemEntity.isLink(directory.path)) {
      throw const FileSystemException('独立数据目录不能是链接');
    }
    await directory.create(recursive: true);
    PathProviderPlatform.instance = IsolatedWindowsPaths(directory);
  }
}
