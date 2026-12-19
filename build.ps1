# Finny 构建脚本
# 用法：在 Finny 仓库根目录执行
#   .\build.ps1          # 仅打 Android APK（按 ABI 分包）
#   .\build.ps1 -Windows  # 仅打 Windows exe
#   .\build.ps1 -All      # 两个都打
#   .\build.ps1 -Run      # Windows 调试模式运行
param(
    [switch]$Windows,
    [switch]$All,
    [switch]$Run
)

$ErrorActionPreference = 'Stop'
$root   = $PSScriptRoot
$appDir = Join-Path $root 'app'

# ---- 环境 ----
$env:PUB_HOSTED_URL          = 'https://pub.flutter-io.cn'
$env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn'
$env:JAVA_HOME                = 'E:\path\Java\jdk-17.0.21.103-hotspot'

# Flutter 加进 PATH（如果还没加）
if (-not (Get-Command flutter -ErrorAction SilentlyContinue)) {
    $env:Path = 'E:\path\flutter\bin;' + $env:Path  # 调整成你的 Flutter 路径
}

Push-Location $appDir
try {
    if ($Run) {
        Write-Host '▶  flutter run -d windows' -ForegroundColor Cyan
        flutter run -d windows
        return
    }

    $buildAndroid = -not $Windows -or $All
    $buildWindows = $Windows -or $All

    if ($buildAndroid) {
        Write-Host '▶  构建 Android APK (release, split-per-abi)…' -ForegroundColor Cyan
        flutter build apk --release --split-per-abi
        $apkDir = Join-Path $appDir 'android\app\build\outputs\flutter-apk'
        Write-Host "✓  APK 位置：$apkDir" -ForegroundColor Green
        Get-ChildItem $apkDir -Filter '*.apk' | ForEach-Object {
            $size = [math]::Round($_.Length / 1MB, 1)
            Write-Host "   $($_.Name)  $size MB"
        }
    }

    if ($buildWindows) {
        Write-Host '▶  构建 Windows exe (release)…' -ForegroundColor Cyan
        flutter build windows --release
        $winDir = Join-Path $appDir 'build\windows\x64\runner\Release'
        Write-Host "✓  exe 位置：$winDir" -ForegroundColor Green
    }
} finally {
    Pop-Location
}
