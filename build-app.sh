#!/bin/bash
# 构建单一 Toolbox.app：设置 App + 内嵌 Agent helper。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
APP="$ROOT/build/Toolbox.app"
PB=/usr/libexec/PlistBuddy

"$ROOT/build-agent.sh"
"$ROOT/build-main.sh"

rm -rf "$APP"
ditto "$ROOT/build/ToolboxMain.app" "$APP"
mv "$APP/Contents/MacOS/ToolboxMain" "$APP/Contents/MacOS/Toolbox"

HELPER_DIR="$APP/Contents/Library/Helper"
mkdir -p "$HELPER_DIR"
ditto "$ROOT/build/ToolboxAgent.app" "$HELPER_DIR/ToolboxAgent.app"

"$PB" -c "Set :CFBundleExecutable Toolbox" "$APP/Contents/Info.plist"
"$PB" -c "Set :CFBundleName Toolbox" "$APP/Contents/Info.plist"
"$PB" -c "Set :CFBundleDisplayName 工具箱" "$APP/Contents/Info.plist"

# 手册随 App 打包，设置页可直接打开，不暴露 Markdown
cp "$ROOT/docs/PLUGIN-AUTHORING-GUIDE.docx" "$APP/Contents/Resources/PluginGuide.docx"

# 只保留单一输出；两个中间 App 产物清理掉
rm -rf "$ROOT/build/ToolboxAgent.app" "$ROOT/build/ToolboxMain.app"

echo "==> 清理 xattr 并签名单一 App"
xattr -cr "$APP" 2>/dev/null || true
rm -rf "$APP/Contents/_CodeSignature"
if ! codesign --force --deep --sign - --timestamp=none "$APP" 2>/dev/null; then
  echo "!! 首次签名失败，递归清理 xattr 后重试"
  find "$APP" -exec xattr -c {} + 2>/dev/null || true
  xattr -cr "$APP" 2>/dev/null || true
  codesign --force --deep --sign - --timestamp=none "$APP"
fi
codesign --verify --deep --strict "$APP"

echo ""
echo "构建完成：$APP"
echo "启动：open \"$APP\""
echo "设置自检：$APP/Contents/MacOS/Toolbox --self-test"
echo "Agent 自检：$HELPER_DIR/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test"
