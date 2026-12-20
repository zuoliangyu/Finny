# Finny 开发与构建。无参数打开菜单，快捷命令见 README.md。
[CmdletBinding(DefaultParameterSetName = 'Windows')]
param(
    [Parameter(ParameterSetName = 'Windows')][switch]$Windows,
    [Parameter(ParameterSetName = 'Android')][switch]$Android,
    [Parameter(ParameterSetName = 'All')][switch]$All,
    [Parameter(ParameterSetName = 'Windows')]
    [Parameter(ParameterSetName = 'Android')][switch]$Run
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$appDir = Join-Path $repoRoot 'app'
$apkDir = Join-Path $appDir 'android\app\build\outputs\flutter-apk'
$flutter = 'flutter'
$jdk = 'E:\path\Java\jdk-17.0.21.103-hotspot'

function Read-FinnyChoice([string]$Title, [string[]]$Items, [string]$Back = '返回') {
    Write-Host ""
    Write-Host $Title -ForegroundColor Cyan
    for ($i = 0; $i -lt $Items.Count; $i++) {
        Write-Host "  $($i + 1)  $($Items[$i])"
    }
    Write-Host "  0  $Back"
    while ($true) {
        $value = Read-Host '请选择'
        if ($null -eq $value) { return 0 }
        $choice = 0
        if ([int]::TryParse($value, [ref]$choice) -and $choice -ge 0 -and $choice -le $Items.Count) {
            return $choice
        }
        Write-Host "请输入 0 到 $($Items.Count) 之间的数字。" -ForegroundColor Yellow
    }
}

function Invoke-FinnyFlutter {
    Write-Host "flutter $args" -ForegroundColor Cyan
    & $flutter @args
    if ($LASTEXITCODE -ne 0) { throw "Flutter 执行失败，退出码 $LASTEXITCODE。" }
}

function Select-FinnyAndroidDevice {
    $json = Invoke-FinnyFlutter devices --machine
    $devices = @(($json -join [Environment]::NewLine | ConvertFrom-Json) |
        Where-Object { $_.targetPlatform -like 'android*' -and $_.isSupported })
    if (!$devices.Count) { throw '未检测到可用的 Android 设备。请启动模拟器或连接手机并授权 USB 调试。' }
    if ($devices.Count -eq 1) { return $devices[0].id }

    $names = $devices | ForEach-Object { "$($_.name)  [$($_.id)]" }
    $choice = Read-FinnyChoice '选择 Android 设备' $names
    if ($choice) { return $devices[$choice - 1].id }
}

function Initialize-FinnyApkOutput {
    # 保留 Gradle 原来的输出目录，避免重定向 Kotlin 缓存。Flutter 只需要在默认位置找到 APK。
    $link = Join-Path $appDir 'build\app\outputs\flutter-apk'
    if (!(Test-Path -LiteralPath $apkDir)) {
        New-Item -ItemType Directory -Path $apkDir -Force | Out-Null
    }
    if (!(Test-Path -LiteralPath $link)) {
        New-Item -ItemType Directory -Path (Split-Path $link) -Force | Out-Null
        New-Item -ItemType Junction -Path $link -Target $apkDir | Out-Null
    }
}

function Get-FinnyNsis {
    $command = Get-Command makensis.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    foreach ($base in @("$env:LOCALAPPDATA\tauri", $env:ProgramFiles, ${env:ProgramFiles(x86)})) {
        if (!$base) { continue }
        $candidate = Join-Path $base 'NSIS\makensis.exe'
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    throw '需要 NSIS 3。安装后请将 makensis.exe 加入 PATH。'
}

function Export-FinnyWindows {
    $root = Join-Path $appDir 'build\windows'
    $release = Join-Path $root 'x64\runner\Release'
    $exe = Get-Item -LiteralPath (Join-Path $release 'finny.exe')
    $nsis = Get-FinnyNsis

    # 从当前构建使用的 Visual Studio 查找 x64 运行库。
    $vs = (Select-String -LiteralPath (Join-Path $root 'x64\CMakeCache.txt') -Pattern '^CMAKE_GENERATOR_INSTANCE:INTERNAL=(.+)$').Matches.Groups[1].Value
    $crt = Get-Item -Path "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if (!$crt) { throw '未找到 Visual C++ x64 运行库，无法生成 Windows 发布包。' }

    # 两版只打包本次编译的程序和运行文件，永远不从用户解压目录取文件。
    $payload = [ordered]@{ 'finny.exe' = $exe.FullName }
    $files = @(Get-ChildItem -LiteralPath $release -Filter '*.dll' -File) +
        @(Get-ChildItem -LiteralPath (Join-Path $release 'data') -File -Recurse)
    foreach ($file in $files) {
        $payload[$file.FullName.Substring($release.Length + 1)] = $file.FullName
    }
    foreach ($name in 'msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
        $payload[$name] = (Get-Item -LiteralPath (Join-Path $crt.FullName $name)).FullName
    }
    $payload['native_assets.json'] = $payload['data\flutter_assets\NativeAssetsManifest.json']

    # 使用同一个文件清单生成安装和卸载指令，卸载时仅清理已知文件及空目录。
    $install = @('!macro InstallPayload')
    $uninstall = @('!macro UninstallPayload')
    $directories = @()
    foreach ($name in $payload.Keys) {
        $dir = Split-Path $name -Parent
        $leaf = Split-Path $name -Leaf
        $target = if ($dir) { '$INSTDIR\' + $dir } else { '$INSTDIR' }
        $install += 'SetOutPath "' + $target + '"'
        $install += 'File "/oname=' + $leaf + '" "' + $payload[$name].Replace('$', '$$') + '"'
        if ($name -ne 'finny.exe') { $uninstall += 'Delete "$INSTDIR\' + $name + '"' }
        while ($dir) {
            $directories += $dir
            $dir = Split-Path $dir -Parent
        }
    }
    foreach ($dir in ($directories | Sort-Object -Unique -Descending)) {
        $uninstall += 'RMDir "$INSTDIR\' + $dir + '"'
    }
    $include = Join-Path $root 'finny-files.nsh'
    $lines = $install + '!macroend' + $uninstall + '!macroend'
    [IO.File]::WriteAllLines($include, [string[]]$lines, [Text.UTF8Encoding]::new($true))
    $info = $exe.VersionInfo
    $version4 = '{0}.{1}.{2}.{3}' -f $info.FileMajorPart, $info.FileMinorPart, $info.FileBuildPart, $info.FilePrivatePart
    $setup = Join-Path $root 'Finny-Setup-x64.exe'
    & $nsis /V2 "/DFileList=$include" "/DSetupPath=$setup" "/DVersion=$($info.ProductVersion)" "/DVersion4=$version4" (Join-Path $appDir 'windows\installer.nsi')
    if ($LASTEXITCODE -ne 0 -or !(Test-Path -LiteralPath $setup)) { throw '安装版打包失败' }
    Write-Host "Windows 安装版  $setup" -ForegroundColor Green

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zipPath = Join-Path $root 'Finny-Windows-x64.zip'
    $temp = Join-Path $root ([IO.Path]::GetRandomFileName())
    $zip = [IO.Compression.ZipFile]::Open($temp, 'Create')
    try {
        foreach ($name in $payload.Keys) {
            $entry = 'Finny/' + $name.Replace('\', '/')
            [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $payload[$name], $entry) | Out-Null
        }
        $zip.CreateEntry('Finny/Finny.portable') | Out-Null
    } finally {
        $zip.Dispose()
    }
    Move-Item -LiteralPath $temp -Destination $zipPath -Force
    Write-Host "Windows 便携版  $zipPath" -ForegroundColor Green
}

function Invoke-FinnyTask([string]$Platform, [bool]$Develop) {
    if ($Develop) {
        $device = 'windows'
        if ($Platform -eq 'Android') {
            $device = Select-FinnyAndroidDevice
            if (!$device) { return }
            Initialize-FinnyApkOutput
        }
        Write-Host 'Finny Dev 使用独立账本。按 r 热重载，R 热重启，q 结束调试。'
        Invoke-FinnyFlutter run --debug -d $device
        return
    }
    if ($Platform -in 'Android', 'All') {
        Initialize-FinnyApkOutput
        Invoke-FinnyFlutter build apk --release --split-per-abi
        foreach ($abi in 'arm64-v8a', 'armeabi-v7a', 'x86_64') {
            $apk = Get-Item -LiteralPath (Join-Path $apkDir "app-$abi-release.apk")
            Write-Host "APK  $($apk.FullName)" -ForegroundColor Green
        }
    }
    if ($Platform -in 'Windows', 'All') {
        Invoke-FinnyFlutter build windows --release
        Export-FinnyWindows
    }
}

$originalJava = $env:JAVA_HOME
$originalPub = $env:PUB_HOSTED_URL
$originalStorage = $env:FLUTTER_STORAGE_BASE_URL
Push-Location -LiteralPath $appDir
try {
    if (!(Get-Command flutter -ErrorAction SilentlyContinue)) { $flutter = 'E:\path\flutter\bin\flutter.bat' }
    if (!$env:JAVA_HOME -and (Test-Path -LiteralPath $jdk)) { $env:JAVA_HOME = $jdk }
    if (!$env:PUB_HOSTED_URL) { $env:PUB_HOSTED_URL = 'https://pub.flutter-io.cn' }
    if (!$env:FLUTTER_STORAGE_BASE_URL) { $env:FLUTTER_STORAGE_BASE_URL = 'https://storage.flutter-io.cn' }

    if ($Windows -or $Android -or $All -or $Run) {
        Invoke-FinnyTask $PSCmdlet.ParameterSetName $Run.IsPresent
        return
    }

    while ($true) {
        $choice = Read-FinnyChoice 'Finny  /  选择平台' @('Windows 桌面端', 'Android 安卓端', '同时构建两端') '退出'
        if (!$choice) { break }
        $platform = @('Windows', 'Android', 'All')[$choice - 1]
        $action = 2
        if ($platform -ne 'All') {
            $label = if ($platform -eq 'Windows') { '构建安装版和便携版' } else { '构建发布版 APK' }
            $action = Read-FinnyChoice "Finny  /  $platform" @('开发运行（热重载）', $label)
            if (!$action) { continue }
        }
        try {
            Invoke-FinnyTask $platform ($action -eq 1)
        } catch {
            Write-Host $_.Exception.Message -ForegroundColor Red
        }
    }
} finally {
    Pop-Location
    $env:JAVA_HOME = $originalJava
    $env:PUB_HOSTED_URL = $originalPub
    $env:FLUTTER_STORAGE_BASE_URL = $originalStorage
}
