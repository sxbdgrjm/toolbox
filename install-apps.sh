#!/bin/bash
# 安装单一 Toolbox.app；旧的两个 App 会先备份再移除。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="/Applications"
SRC="$ROOT/build/Toolbox.app"
TARGET="$DEST/Toolbox.app"
BACKUP_ROOT="$HOME/Library/Application Support/Toolbox/backups"
STAMP="$(date +%Y%m%d-%H%M%S)"

if [ ! -d "$SRC" ]; then
  echo "缺少 $SRC，请先运行 ./build-app.sh"
  exit 1
fi

pkill -f "Toolbox.app/Contents/MacOS/Toolbox" 2>/dev/null || true
pkill -f "Toolbox.app/Contents/Library/Helper/ToolboxAgent.app" 2>/dev/null || true
pkill -f "ToolboxAgent.app/Contents/MacOS/ToolboxAgent" 2>/dev/null || true
pkill -f "ToolboxMain.app/Contents/MacOS/ToolboxMain" 2>/dev/null || true
sleep 0.5

mkdir -p "$BACKUP_ROOT"
for old in "$TARGET" "$DEST/ToolboxAgent.app" "$DEST/ToolboxMain.app"; do
  if [ -d "$old" ]; then
    name="$(basename "$old" .app)"
    backup="$BACKUP_ROOT/$name-$STAMP.app"
    if mv "$old" "$backup" 2>/dev/null; then
      echo "已备份旧版：$backup"
    else
      rm -rf "$old"
    fi
  fi
done

rm -rf "$TARGET"
ditto "$SRC" "$TARGET"
xattr -cr "$TARGET" 2>/dev/null || true
HELPER_TARGET="$TARGET/Contents/Library/Helper/ToolboxAgent.app"
rm -rf "$TARGET/Contents/_CodeSignature" "$HELPER_TARGET/Contents/_CodeSignature"
# 与 build-app 一致：ad-hoc 使用固定 identifier designated requirement，避免更新后 TCC 失配。
codesign --force --sign - --timestamp=none \
  --requirements '=designated => identifier "local.toolbox.agent"' "$HELPER_TARGET"
codesign --force --sign - --timestamp=none \
  --requirements '=designated => identifier "local.toolbox.main"' "$TARGET"
codesign --verify --deep --strict "$TARGET"

echo "已安装：${TARGET}（单一 App，内嵌 Agent helper）"
open "$TARGET"
