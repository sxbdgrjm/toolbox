#!/bin/bash
# 把 build/ 里的两个 App 覆盖安装到 /Applications（不备份旧版）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="/Applications"

for app in ToolboxAgent ToolboxMain; do
  SRC="$ROOT/build/$app.app"
  TARGET="$DEST/$app.app"

  if [ ! -d "$SRC" ]; then
    echo "缺少 $SRC，请先运行 build-agent.sh / build-main.sh"
    exit 1
  fi

  pkill -f "$app.app/Contents/MacOS/$app" 2>/dev/null || true
  sleep 0.3
  rm -rf "$TARGET"
  ditto "$SRC" "$TARGET"

  # 复制后清理扩展属性 / 旧签名，再重新 ad-hoc 签名，避免 codesign 报 detritus
  xattr -cr "$TARGET"
  rm -rf "$TARGET/Contents/_CodeSignature"
  codesign --force --deep --sign - --timestamp=none "$TARGET"
  codesign --verify --deep --strict "$TARGET"

  echo "已安装：$TARGET"
done
