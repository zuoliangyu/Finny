#!/usr/bin/env bash
# Finny 在 macOS 和 Linux 上的开发与构建。Windows 请用 menu.ps1。
set -euo pipefail

usage() {
  cat <<'EOF'
用法：scripts/build.sh <命令>

  run     开发运行，使用独立的 Finny Dev 账本
  linux   构建 Linux 压缩包和 deb 安装包（在 Linux 上执行）
  macos   构建 macOS 磁盘映像（在 macOS 上执行）
  ios     构建未签名的 iOS 安装包（在 macOS 上执行）
  android 按 CPU 架构构建 Android 安装包（在 macOS 或 Linux 上执行）
EOF
}

app="$(cd "$(dirname "${BASH_SOURCE[0]}")/../app" && pwd)"
cd "$app"
version="$(sed -n 's/^version: *\([^+]*\).*/\1/p' pubspec.yaml)"
system="$(uname -s)"
dist="$app/build/dist"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

need() {
  [ "$system" = "$1" ] || { echo "此命令需要在 $2 上执行" >&2; exit 1; }
}

build_linux() {
  need Linux Linux
  flutter build linux --release
  local arch deb_arch bundle
  case "$(uname -m)" in
    x86_64) arch=x64 deb_arch=amd64 ;;
    aarch64) arch=arm64 deb_arch=arm64 ;;
    *) echo "不支持的架构：$(uname -m)" >&2; exit 1 ;;
  esac
  bundle="build/linux/$arch/release/bundle"
  mkdir -p "$dist"

  mkdir "$work/tar"
  cp -r "$bundle" "$work/tar/Finny"
  tar -C "$work/tar" --owner=0 --group=0 -czf "$dist/Finny-Linux-$arch.tar.gz" Finny
  echo "压缩包  $dist/Finny-Linux-$arch.tar.gz"

  if ! command -v dpkg-deb >/dev/null; then
    echo "没有 dpkg-deb，跳过 deb 安装包"
    return
  fi
  local root="$work/deb"
  mkdir -p "$root/DEBIAN" "$root/opt" "$root/usr/share/applications" "$root/usr/share/icons/hicolor/256x256/apps"
  cp -r "$bundle" "$root/opt/finny"
  cp linux/packaging/com.finny.finny.desktop "$root/usr/share/applications/"
  cp linux/runner/resources/finny.png "$root/usr/share/icons/hicolor/256x256/apps/com.finny.finny.png"
  cat > "$root/DEBIAN/control" <<EOF
Package: finny
Version: $version
Architecture: $deb_arch
Maintainer: Finny <noreply@users.noreply.github.com>
Section: misc
Priority: optional
Depends: libgtk-3-0 | libgtk-3-0t64, libsecret-1-0
Recommends: gnome-keyring | kwalletmanager, xdg-desktop-portal, fonts-noto-cjk
Description: 极简个人支出记账本
EOF
  chmod -R u=rwX,go=rX "$root"
  dpkg-deb --root-owner-group --build "$root" "$dist/Finny-Linux-$arch.deb" >/dev/null
  echo "安装包  $dist/Finny-Linux-$arch.deb"
}

build_macos() {
  need Darwin macOS
  flutter build macos --release
  mkdir -p "$dist" "$work/dmg"
  ditto build/macos/Build/Products/Release/Finny.app "$work/dmg/Finny.app"
  codesign --verify --deep --strict "$work/dmg/Finny.app"
  ln -s /Applications "$work/dmg/Applications"
  hdiutil create -volname Finny -srcfolder "$work/dmg" -ov -format UDZO "$dist/Finny-macOS.dmg"
  echo "磁盘映像  $dist/Finny-macOS.dmg"
}

build_ios() {
  need Darwin macOS
  flutter build ios --release --no-codesign
  mkdir -p "$dist" "$work/Payload"
  ditto build/ios/iphoneos/Runner.app "$work/Payload/Runner.app"
  rm -f "$dist/Finny-iOS-unsigned.ipa"
  (cd "$work" && zip -qry "$dist/Finny-iOS-unsigned.ipa" Payload)
  echo "未签名安装包  $dist/Finny-iOS-unsigned.ipa"
}

build_android() {
  # Gradle 沿用自己的输出目录，Flutter 只在 build/app 下找 APK，用链接接上。
  local out="$app/android/app/build/outputs/flutter-apk"
  local link="$app/build/app/outputs/flutter-apk"
  mkdir -p "$out" "$(dirname "$link")" "$dist"
  [ -e "$link" ] || ln -s "$out" "$link"
  flutter build apk --release --split-per-abi
  local abi
  for abi in arm64-v8a armeabi-v7a x86_64; do
    cp "$out/app-$abi-release.apk" "$dist/Finny-Android-$abi.apk"
    echo "安装包  $dist/Finny-Android-$abi.apk"
  done
}

case "${1:-}" in
  run)
    shift
    # 不指定设备时运行本机桌面版，例如 scripts/build.sh run -d <iPhone 设备号>
    if [ $# -eq 0 ]; then
      if [ "$system" = Darwin ]; then set -- -d macos; else set -- -d linux; fi
    fi
    flutter run --debug "$@"
    ;;
  linux) build_linux ;;
  macos) build_macos ;;
  ios) build_ios ;;
  android) build_android ;;
  *) usage; [ -z "${1:-}" ] || exit 1 ;;
esac
