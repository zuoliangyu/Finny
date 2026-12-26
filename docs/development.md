# 开发说明

[返回 README](../README.md)

## 环境要求

- Flutter 3.50+（`E:\path\flutter` 或系统 PATH 里）
- Android 需要 Android SDK 和 JDK 17
- Windows 开发需要 Visual Studio 的「使用 C++ 的桌面开发」工作负载及 x64 运行库。打包另需 NSIS 3，脚本会查找 PATH、NSIS 标准安装目录及本机 Tauri 的 NSIS 缓存。
- macOS 和 iOS 只能在 Mac 上构建，需要 Xcode。最低支持 macOS 12 和 iOS 15。
- Linux 在 Ubuntu / Debian 上安装：`sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libsecret-1-dev`。

## 目录结构

```
Finny/
├── app/                  # Flutter 项目
│   ├── lib/
│   │   ├── main.dart     # 启动入口
│   │   ├── app.dart      # 应用根组件
│   │   ├── core/         # 金额解析、自然语言录入、分类流水线、预算与趋势模型
│   │   ├── data/         # SQLite 数据库、数据模型、Repository
│   │   ├── services/     # ai/、backup/、import/、sync/ 及本机设置与存储
│   │   ├── state/        # AppState（ChangeNotifier）
│   │   └── ui/           # theme/ 与按功能分组的页面（home、entry、budget、trends…）
│   └── test/             # 与 lib/ 对应的 core、data、services、ui 测试
├── docs/                 # 使用文档、开发说明与界面原型
├── rules/                # 识别规则（JSON + 签名）
├── scripts/              # menu.ps1（Windows / Android）与 build.sh（macOS / Linux / iOS）
└── README.md
```

## 开发与构建菜单

在仓库根目录打开 PowerShell，执行 `.\scripts\menu.ps1`。先选 Windows 桌面端或 Android 安卓端，再选开发运行或构建。Windows 构建会同时生成安装版和便携版。主菜单选 3 可依次构建 Android 和 Windows。输入 0 返回上一级或退出。

Android 开发前请启动模拟器，或在手机上开启 USB 调试并授权连接。单台设备自动选中，多台设备按编号选择。调试期间按 `r` 热重载、`R` 热重启、`q` 停止运行并返回菜单。

也可直接使用快捷命令，完成后退出脚本。

| 目标 | 开发运行 | 构建发布版 |
|---|---|---|
| Windows | `.\scripts\menu.ps1 -Windows -Run` 或 `.\scripts\menu.ps1 -Run` | `.\scripts\menu.ps1 -Windows` |
| Android | `.\scripts\menu.ps1 -Android -Run` | `.\scripts\menu.ps1 -Android` |
| 两端 | 分别启动 | `.\scripts\menu.ps1 -All` |

`scripts/menu.ps1` 优先使用 PATH 中的 Flutter、已设置的 `JAVA_HOME` 和镜像变量。未设置时使用本机默认路径及 Flutter 国内镜像。脚本退出时恢复原工作目录和环境变量。

## macOS、Linux 与 iOS

在对应系统的终端中执行，产物在 `app/build/dist/`。

| 目标 | 开发运行 | 构建发布版 |
|---|---|---|
| macOS | `bash scripts/build.sh run` | `bash scripts/build.sh macos` |
| Linux | `bash scripts/build.sh run` | `bash scripts/build.sh linux` |
| iOS | `bash scripts/build.sh run -d <设备号>` | `bash scripts/build.sh ios` |
| Android | `bash scripts/build.sh run -d <设备号>` | `bash scripts/build.sh android` |

`flutter devices` 可查看设备号。在 iPhone 或 iPad 上运行前，先用 Xcode 打开 `app/ios/Runner.xcworkspace`，在 Signing & Capabilities 中选择自己的开发团队。

GitHub Actions 的「构建」工作流在推送到 `main`、提交 PR 或手动触发时运行：在 Ubuntu、Windows 和 macOS 上执行静态分析与测试，并构建 Android、Windows、Linux、macOS 和未签名的 iOS 产物。没有配置正式签名时，Android 产物使用每次都不同的临时签名，只能用来检查构建，不要装到日常使用的手机上。

## 发版

推送 `v` 开头的标签会触发「发版」工作流：核对版本和签名，跑完全部测试并构建五个平台，最后生成 Release 草稿。草稿只有仓库成员可见，核对附件和说明后在 GitHub 上手动发布。

1. 修改 `app/pubspec.yaml` 和 `app/lib/core/version.dart` 中的版本号，两处必须一致。例如 `0.2.0+2` 改为 `0.3.0+3`，`+` 后面的构建号每次都要增加。
2. 提交并推送到 `main`，等「构建」工作流通过。
3. 推送标签：`git tag v0.3.0`，再执行 `git push origin v0.3.0`。标签与版本号不一致，或构建号没有增加时，工作流会停止。

### Android 正式签名

首次发版前需要生成签名文件。签名文件或密码丢失后，已安装的用户再也无法覆盖升级，请在仓库之外另行备份。

```powershell
keytool -genkeypair -v -keystore finny.jks -alias finny -keyalg RSA -keysize 4096 -validity 10000
```

在仓库的 Settings → Secrets and variables → Actions 中添加：

| 名称 | 内容 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | 签名文件的 Base64：`[Convert]::ToBase64String([IO.File]::ReadAllBytes("$PWD\finny.jks")) \| Set-Clipboard` |
| `ANDROID_KEYSTORE_PASSWORD` | 签名文件密码 |
| `ANDROID_KEY_ALIAS` | `finny` |
| `ANDROID_KEY_PASSWORD` | 密钥密码，默认与签名文件密码相同 |

本机构建也要使用同一签名时，新建 `app/android/key.properties`，该文件已被 Git 忽略：

```properties
storeFile=D:/keys/finny.jks
storePassword=签名文件密码
keyAlias=finny
keyPassword=密钥密码
```

## 开发隔离

菜单的「开发运行」明确使用 Debug。Debug 和 Profile 均显示为 Finny Dev，使用橙色应用图标。Windows 开发版、安装版和便携版分别保存数据库、普通设置、密钥和本地快照。开发版优先使用独立目录，即使程序旁存在便携标记也不读取便携账本。独立目录不可用时会提示错误，不会回退到安装版。

- Android、macOS、iOS 和 Linux 开发版的应用标识为 `com.finny.finny.dev`，正式版为 `com.finny.finny`。两个版本可以并存，账本、设置和密钥互相独立。
- Dev 的 AI 与同步需要单独配置。开发版使用网盘的 `Finny-Dev/` 子目录，正式版使用 `Finny/`。开发数据不会自动复制到正式版。
- 新环境默认创建空账本。需要测试数据时可手动用备份初始化 Dev，启动不会自动重新复制。隔离属于应用数据路径隔离，同一 Windows 用户下运行的程序仍具备该用户的文件访问权限。
- `flutter clean` 会删除项目构建目录。请将日常使用的便携版完整解压到项目之外，避免把唯一的个人账本留在 `app/build` 中。直接运行无便携标记的 Windows Release 程序会打开正式账本。

## 构建产物

### Android

产物在 `app\android\app\build\outputs\flutter-apk\`，按手机 CPU 架构分了三个包：

| 文件 | 适用设备 |
|------|----------|
| `app-arm64-v8a-release.apk` | 2019 年以后的绝大多数 Android 手机 |
| `app-armeabi-v7a-release.apk` | 较旧的 32 位 Android 手机 |
| `app-x86_64-release.apk` | Android 模拟器 |

多数新手机使用 `arm64-v8a`。没有配置[正式签名](#android-正式签名)时使用本机的调试签名，只适合本地试用。脚本在 `app\build\app\outputs\flutter-apk` 创建指向实际 APK 输出目录的目录联接，供 Flutter 查找安装包。

升级时直接在手机上打开新的 APK，或执行 `adb install -r <APK 路径>`，账本会保留。注意：

- 不要用 `flutter install` 或 `flutter run --release` 升级日常使用的版本。前者会先卸载旧版，后者在覆盖失败时也会卸载，**账本会随之删除**。
- 从调试签名换成正式签名时无法覆盖安装，必须卸载一次。请先在「备份与恢复」中导出备份并保存到应用之外，再卸载、安装和恢复。AI 和同步需要重新配置。
- 不要装回旧的安装包。0.1.0 没有降级保护，会破坏新版账本的结构。

### Windows 桌面版

执行 `.\scripts\menu.ps1 -Windows` 后，在 `app\build\windows\` 下生成两个 x64 发布包，均包含所需运行库。

| 版本 | 文件 | 使用方式 |
|---|---|---|
| 安装版 | `Finny-Setup-x64.exe` | 中文向导，默认安装至 `%LOCALAPPDATA%\Programs\Finny`。创建开始菜单入口，可选桌面快捷方式。从 Windows「已安装的应用」卸载，保留个人数据。 |
| 便携版 | `Finny-Windows-x64.zip` | 完整解压到可写目录，运行 `Finny\finny.exe`。保留同目录的 `Finny.portable` 标记、DLL 和 `data` 运行文件。首次使用会创建 `UserData`。 |

安装版和便携版各自保存账本，互不读取；两版均可在设置中查看当前数据目录。

移动便携版前请先退出应用，再复制整个目录。升级时保留 `UserData`，不要将安装版装进便携目录。账本、普通设置和本地快照可以随目录迁移。AI 配置和同步凭据受 Windows DPAPI 保护，换电脑或 Windows 用户后需重新填写。请勿将包含个人数据的目录当作发布包分享。

### macOS

`Finny-macOS.dmg` 同时支持 Apple 芯片和 Intel。打开后将 Finny 拖入「应用程序」。当前使用临时签名，没有经过苹果公证，从网上下载后首次打开会被拦截，需在「系统设置 → 隐私与安全性」中点「仍要打开」。更新后系统可能再次询问钥匙串权限，选「始终允许」即可。

正式分发需要付费的 Apple 开发者账号，用 Developer ID 证书签名并公证。

### Linux

| 文件 | 使用方式 |
|---|---|
| `Finny-Linux-x64.deb` | Ubuntu 22.04、Debian 12 及更新版本执行 `sudo apt install ./Finny-Linux-x64.deb`，安装到 `/opt/finny` 并创建菜单入口 |
| `Finny-Linux-x64.tar.gz` | 其他发行版解压后运行 `Finny/finny`，需已安装 GTK 3 和 libsecret |

在 ARM 设备上构建时，文件名中的 `x64` 为 `arm64`。保存 AI 配置和同步凭据需要 GNOME Keyring 或 KWallet 等密钥库服务，选择和保存文件需要 xdg-desktop-portal，主流桌面环境均已自带。没有密钥库服务时仍可记账。

### iOS

`Finny-iOS-unsigned.ipa` 没有签名，不能直接安装，需要用自己的证书重新签名，或在 Mac 上用 Xcode 运行到设备。免费 Apple 账号签名的应用 7 天后需要重新安装，覆盖安装会保留账本。上架或通过 TestFlight 分发需要付费的开发者账号。

## 运行测试

```powershell
cd app
flutter test
```
