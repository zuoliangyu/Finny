# 备份、恢复与数据位置

[返回 README](../../README.md)

## 备份与恢复

在「设置 → 备份与恢复」导出 JSON。文件包含账单、分类、分类记忆、预算变更、预算偏好和订阅，不包含 AI 配置和密钥。**文件未加密，请妥善保存。**

恢复前先断开个人同步，核对笔数、日期范围及订阅数。确认后替换当前账本，不合并数据。导入、同步合并、恢复前的本地快照各保留最近一份。恢复时重置同步进度，重新加载会检查到期订阅。重新连接前请核对云端是否还有此前的记录。

可以恢复 `finny-2` 和 `finny-3` 格式的备份，更早的开发阶段备份不再支持。新版本导出的备份不能在旧版本中恢复。

## 升级账本

新版本首次打开旧账本时会升级数据库，并先在同一目录保留原文件，例如 `finny.db.v3.bak`。确认升级后的账本无误，可自行删除。该文件与账本一样未加密。

升级后的账本不能再用旧版本打开。新版本遇到由更新版本创建的账本时会提示升级，不改动账本。Android 和 iOS 版的账本不进入系统云备份，换手机请使用备份文件或个人同步。卸载应用会删除账本，请先导出备份。

## 数据位置

| 平台 | 路径 |
|------|------|
| Windows 开发版（Debug / Profile） | `%LOCALAPPDATA%\Finny-Dev\` |
| Windows 安装版（Release） | `%APPDATA%\com.finny\finny\` |
| Windows 便携版 | `finny.exe` 同级的 `UserData\` |
| macOS | `~/Library/Containers/com.finny.finny/Data/Library/Application Support/com.finny.finny/` |
| Linux | `~/.local/share/com.finny.finny/` |
| Android、iOS | 应用私有数据目录，无法直接访问 |

macOS 和 Linux 开发版的目录名为 `com.finny.finny.dev`。桌面版可在设置页底部查看当前数据目录。
