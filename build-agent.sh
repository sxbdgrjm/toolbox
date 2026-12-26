#!/bin/bash
# 不依赖 Xcode 工程，直接用 swiftc 编出 Agent 的 .app 并 ad-hoc 签名。
# Xcode license 未接受时自动回退到 Command Line Tools。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
APP="$ROOT/build/ToolboxAgent.app"
ARCH="$(uname -m)"
PB=/usr/libexec/PlistBuddy

# 版本与构建号统一来源：VERSION（x.y.z 或 x.y.z-beta.xx）。CFBundleShortVersionString 与 CFBundleVersion 都写该版本。
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.(0[1-9]|[1-9][0-9]))?$ ]]; then
  echo "!! VERSION 非法：${VERSION:-<empty>}（需要 x.y.z 或 x.y.z-beta.xx，Beta 序号 01–99，且不能含空白）" >&2
  exit 1
fi

if xcrun --show-sdk-path >/dev/null 2>&1; then
  SDK="$(xcrun --show-sdk-path)"
  SWIFTC="$(xcrun --find swiftc)"
else
  echo "!! xcrun 不可用（Xcode license 未接受？），回退到 Command Line Tools"
  SDK="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
  SWIFTC="/Library/Developer/CommandLineTools/usr/bin/swiftc"
fi

# 先清空中间产物，避免已删除/改名的资源残留在旧 bundle 里被 build-app.sh 一并打包。
rm -rf "$APP"
mkdir -p "$BUILD/tmp" "$BUILD/modulecache" \
         "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "==> 编译 Apps/ToolboxAgent + Apps/Shared (target: ${ARCH}-apple-macos14.0)"
TMPDIR="$BUILD/tmp" \
CLANG_MODULE_CACHE_PATH="$BUILD/modulecache" \
"$SWIFTC" \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macos14.0" \
  -module-cache-path "$BUILD/modulecache" \
  -swift-version 5 \
  -O \
  -framework AppKit \
  -framework SwiftUI \
  -framework Carbon \
  -framework ApplicationServices \
  -framework Security \
  -framework AVFoundation \
  -o "$APP/Contents/MacOS/ToolboxAgent" \
  "$ROOT"/Apps/ToolboxAgent/Sources/*.swift \
  "$ROOT"/Apps/Shared/*.swift

cp "$ROOT/Apps/ToolboxAgent/Info.plist" "$APP/Contents/Info.plist"
# 两份 Info.plist 的版本号 / 构建号都从 VERSION 生成（CFBundleVersion 写点分版本，避免 4.1.100 与 4.2.0 碰撞）。
"$PB" -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
"$PB" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"
cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp -R "$ROOT/Resources/en.lproj" "$APP/Contents/Resources/"

echo "==> 清理 xattr 并做 ad-hoc 签名"
sign_app() {
  local app="$1"
  rm -rf "$app/Contents/_CodeSignature"
  xattr -cr "$app" 2>/dev/null || true
  if codesign --force --sign - --timestamp=none "$app" 2>/dev/null; then
    return 0
  fi
  echo "!! 首次签名失败，递归清理 xattr 后重试"
  find "$app" -exec xattr -c {} + 2>/dev/null || true
  xattr -cr "$app" 2>/dev/null || true
  codesign --force --sign - --timestamp=none "$app"
}
sign_app "$APP" || {
  echo "!! codesign 失败：$APP"
  exit 1
}

echo ""
echo "构建完成：${APP}（v${VERSION}）"
echo "统一 App：./build-app.sh && ./run-app.sh"
echo "自检：$APP/Contents/MacOS/ToolboxAgent --self-test"
