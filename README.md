# Finny

手动录入 + AI 自动分类的个人记账应用，支持 Windows 桌面和 Android。数据全部存在本机，不经过任何服务器。

## 功能

- **一句话录入**：输入「午饭 35」「昨天晚上烧烤 60」，本地识别金额、时间和描述
- **自动分类**：历史记录 → 关键词 → AI（三级流水线，确认后下次不再调 AI）
- **月预算**：设置金额和起始日，实时显示剩余、今日还可花，超支提醒
- **趋势图**：本月累计曲线对比上月、近 6 个月折线、分类变化对比
- **识别规则**：从 GitHub 自动同步，支持微信 / 支付宝账单识别（Android 无障碍，待后续版本）

## 目录结构

```
Finny/
├── app/              # Flutter 项目
│   ├── lib/
│   │   ├── core/     # 金额解析、自然语言录入、分类流水线、预算计算
│   │   ├── data/     # SQLite 数据库、Repository
│   │   ├── services/ # AI 客户端、设置存储（Key 存系统密钥库）
│   │   ├── state/    # AppState（ChangeNotifier）
│   │   └── ui/       # 首页、记一笔、预算、趋势、设置
│   └── test/         # 34 个单元测试
├── rules/            # 识别规则（JSON + 签名）
├── prototype/        # 原型 HTML（开发参考）
├── build.ps1         # 构建脚本
└── README.md
```

## 快速开始

### 环境要求

- Flutter 3.50+（`E:\path\flutter` 或系统 PATH 里）
- Android SDK（打 APK 时需要，路径 `D:\Android\Sdk`）
- Windows：Visual Studio 2022 + 桌面 C++ 工作负载

### 构建 APK（分发给 Android 手机用）

```powershell
.\build.ps1
```

产物在 `app\android\app\build\outputs\flutter-apk\`，按手机 CPU 架构分了三个包：

| 文件 | 适用设备 |
|------|----------|
| `app-arm64-v8a-release.apk` | 2019 年以后的绝大多数 Android 手机 |
| `app-armeabi-v7a-release.apk` | 较旧的 32 位 Android 手机 |
| `app-x86_64-release.apk` | Android 模拟器 |

不确定用哪个就发 `arm64-v8a`，现在主流手机都支持。

### 构建 Windows 安装包

```powershell
.\build.ps1 -Windows
```

产物在 `app\build\windows\x64\runner\Release\`，把整个 `Release` 文件夹打 zip 发给对方就可以用。

### 同时构建两个平台

```powershell
.\build.ps1 -All
```

### 在本机调试运行（Windows）

```powershell
.\build.ps1 -Run
# 或者直接
cd app; flutter run -d windows
```

## 设置 AI 分类

在设置页面填写兼容 OpenAI Chat Completions 接口的参数：

| 字段 | 示例 |
|------|------|
| 接口地址 | `https://api.deepseek.com/v1` |
| API Key | `sk-...` |
| 模型名 | `deepseek-chat` |

国内可用的选项：DeepSeek、智谱 GLM、通义千问等，只要支持 OpenAI 格式都行。  
Key 只存在本机系统密钥库（Windows DPAPI），不写入数据库。每次只发一句描述和分类名单给 AI，不发金额或其他账单数据。

## 数据位置

| 平台 | 路径 |
|------|------|
| Windows | `%APPDATA%\com.finny\finny\` |
| Android | 应用私有数据目录（无 root 无法直接访问） |

## 识别规则

`rules/rules.json` 是 Android 无障碍自动记账用的解析规则，格式说明见 `rules/README.md`。  
App 内可以在设置 → 识别规则里手动同步，或配置每 6 小时自动从 GitHub 拉取最新版本。

## 运行测试

```powershell
cd app
flutter test
```

## 修改构建脚本里的路径

如果 Flutter 或 JDK 装在不同位置，编辑 `build.ps1` 顶部的两行：

```powershell
$env:JAVA_HOME = 'E:\path\java\jdk1.8.0_202'   # 改成你的 JDK 目录
$env:Path = 'E:\path\flutter\bin;' + $env:Path  # 改成你的 Flutter bin 目录
```
