#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/LiquidGlassDemo.app"
ARCH="$(uname -m)"

SDK="$(xcrun --show-sdk-path)"
SWIFTC="$(xcrun --find swiftc)"

mkdir -p "$APP/Contents/MacOS"
"$SWIFTC" \
  -sdk "$SDK" \
  -target "${ARCH}-apple-macos14.0" \
  -swift-version 5 \
  -O \
  -framework AppKit \
  -framework SwiftUI \
  -o "$APP/Contents/MacOS/LiquidGlassDemo" \
  "$ROOT/main.swift"

cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
xattr -cr "$APP"
rm -rf "$APP/Contents/_CodeSignature"
codesign --force --sign - --timestamp=none "$APP" >/dev/null 2>&1 || true

echo "构建完成：$APP"
