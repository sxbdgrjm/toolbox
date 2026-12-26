#!/bin/bash
# 构建单一 Toolbox.app：设置 App + 内嵌 Agent helper。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
BUILD="$ROOT/.build"
APP="$ROOT/build/Toolbox.app"
PB=/usr/libexec/PlistBuddy

# 版本 / 构建号的唯一来源：VERSION（x.y.z 或 x.y.z-beta.xx，去除空白后必须匹配）。
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta\.(0[1-9]|[1-9][0-9]))?$ ]]; then
  echo "!! VERSION 非法：${VERSION:-<empty>}（需要 x.y.z 或 x.y.z-beta.xx，Beta 序号 01–99，且不能含空白）" >&2
  exit 1
fi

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

# 主 App 与 helper 的 Info.plist 由 build-main.sh / build-agent.sh 从 VERSION 统一生成
# （CFBundleShortVersionString 与 CFBundleVersion 都写点分版本，如 4.0.9）；
# 这里再兜底写一次，保证最终统一 App 的两个值一致。
"$PB" -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
"$PB" -c "Set :CFBundleVersion $VERSION" "$APP/Contents/Info.plist"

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
echo "构建完成：${APP}（v${VERSION}）"
echo "启动：open \"$APP\""
echo "设置自检：$APP/Contents/MacOS/Toolbox --self-test"
echo "Agent 自检：$HELPER_DIR/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test"
