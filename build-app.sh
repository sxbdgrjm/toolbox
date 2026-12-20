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

VERSION="$(tr -d '\n' < "$ROOT/VERSION")"
"$PB" -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
# 不要因为主 App 发版就改 helper 的 Info.plist：
# ad-hoc 签名下 helper 的 cdhash 会被 Info 重新封签而改变，系统辅助功能 TCC 授权随即静默失效。
# 只有 Agent 代码真正变更时才更新 helper Info，并把它和 helper 二进制一起放进升级包 payload。


# 只保留单一输出；两个中间 App 产物清理掉
rm -rf "$ROOT/build/ToolboxAgent.app" "$ROOT/build/ToolboxMain.app"

echo "==> 清理 xattr 并用稳定 designated requirement 签名（ad-hoc 兼容 TCC）"
xattr -cr "$APP" 2>/dev/null || true
HELPER_APP="$HELPER_DIR/ToolboxAgent.app"
rm -rf "$APP/Contents/_CodeSignature" "$HELPER_APP/Contents/_CodeSignature"
for attempt in 1 2 3; do
  if codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.agent"' "$HELPER_APP" 2>/dev/null \
     && codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.main"' "$APP" 2>/dev/null; then
    break
  fi
  echo "!! 签名失败，清理 xattr 重试 ($attempt/3)"
  find "$APP" -exec xattr -c {} + 2>/dev/null || true
  if [ "$attempt" = 3 ]; then
    codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.agent"' "$HELPER_APP"
    codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.main"' "$APP"
  fi
done
codesign --verify --deep --strict "$APP"
if ! codesign -d -r- "$HELPER_APP" 2>&1 | grep -q 'identifier "local.toolbox.agent"'; then
  echo "!! helper designated requirement 不是 identifier 固定规则"
  exit 1
fi

echo ""
echo "构建完成：$APP"
echo "启动：open \"$APP\""
echo "设置自检：$APP/Contents/MacOS/Toolbox --self-test"
echo "Agent 自检：$HELPER_DIR/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test"
