# Finny

极简个人支出记账本，支持 Windows、macOS、Linux、Android 和 iOS。账本保存在本机，不配置 AI 也能记账。调用 AI 分类时，消费描述和分类名会发送至你指定的服务。主动使用「问 AI」时发送问题、近期对话和本地消费汇总。

## 功能

- **一句话录入**：输入「午饭 35」「电脑 5,999元」「打车35块5」，本地识别金额、时间和描述，多个数字时可一键改选
- **自动分类**：历史记录 → 关键词 → AI（三级流水线，确认后下次不再调 AI）
- **分类图标**：12 个默认分类使用内置图标，在设置中可自定义 emoji 或单字
- **AI 全量扫描**：批量核对历史分类，预览差异后逐笔决定是否采纳
- **月预算**：设置金额和起始日，实时显示剩余、今日还可花，超支提醒
- **趋势图**：默认跟随首页所选月份，可前后翻月，对比上月、近 6 个月和分类变化
- **查账**：按备注、分类名或精确金额查找，可按时间或金额排序
- **订阅管理**：待扣预留、实付金额、扣款记录，以及每月和每年折算
- **导入账单**：支持 Finny Excel 模板、咔皮记账 XLSX、BeeCount 和通用 UTF-8 CSV
- **个人同步**：可选坚果云或自有 HTTPS WebDAV，两端离线记账后按记录合并
- **备份与恢复**：导出本地 JSON，或预览并恢复已导出的备份
- **浅色与深色**：跟随系统切换

## 快速开始

### 环境要求

- Flutter 3.50+（`E:\path\flutter` 或系统 PATH 里）
- Android 需要 Android SDK 和 JDK 17
- Windows 开发需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载及 x64 运行库；打包另需 NSIS 3
- macOS 和 iOS 需要在 Mac 上安装 Xcode
- Linux 需要 clang、CMake、Ninja、GTK 3 和 libsecret 开发包，安装命令见[开发说明](docs/development.md)

### 开发与构建

Windows 和 Android 在仓库根目录打开 PowerShell，执行 `.\scripts\menu.ps1`，按菜单选择平台和操作。也可直接使用快捷命令：

| 目标 | 开发运行 | 构建发布版 |
|---|---|---|
| Windows | `.\scripts\menu.ps1 -Windows -Run` 或 `.\scripts\menu.ps1 -Run` | `.\scripts\menu.ps1 -Windows` |
| Android | `.\scripts\menu.ps1 -Android -Run` | `.\scripts\menu.ps1 -Android` |
| 两端 | 分别启动 | `.\scripts\menu.ps1 -All` |

macOS、Linux 和 iOS 使用 `scripts/build.sh`：

| 目标 | 开发运行 | 构建发布版 |
|---|---|---|
| macOS | `bash scripts/build.sh run` | `bash scripts/build.sh macos` |
| Linux | `bash scripts/build.sh run` | `bash scripts/build.sh linux` |
| iOS | `bash scripts/build.sh run -d <设备号>` | `bash scripts/build.sh ios`（未签名） |

也可在 GitHub Actions 的「构建」工作流中下载五个平台的产物。发版和 Android 正式签名见[开发说明](docs/development.md#发版)。

### 运行测试

```powershell
cd app
flutter test
```

## 文档

| 文档 | 内容 |
|---|---|
| [消费问答与 AI 分类](docs/guide/ai.md) | 问 AI、AI 配置、协议选择与全量扫描 |
| [预算与订阅](docs/guide/budget-subscriptions.md) | 往月预算、顺延、订阅规则与桌面布局 |
| [导入账单](docs/guide/import.md) | Excel 模板、咔皮记账、BeeCount 与通用 CSV |
| [个人同步](docs/guide/sync.md) | 坚果云、自定义 WebDAV 与合并规则 |
| [备份与恢复](docs/guide/backup.md) | 导出、恢复与数据位置 |
| [开发说明](docs/development.md) | 目录结构、开发隔离、构建产物与脚本环境 |
| [识别规则](rules/README.md) | Android 自动记账规则格式（规划中） |
| [界面原型](docs/prototype/index.html) | 早期设计稿，当前界面以应用为准 |

## 目录结构

```
Finny/
├── app/              # Flutter 项目（lib/ 分层结构见 docs/development.md）
├── docs/             # 使用文档、开发说明与界面原型
├── rules/            # 识别规则（JSON + 签名）
├── scripts/          # menu.ps1（Windows / Android）与 build.sh（macOS / Linux / iOS）
└── README.md
```
