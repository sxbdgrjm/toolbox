#!/bin/bash
# 把 build/ 里的两个 App 覆盖安装到 /Applications。
# 覆盖前先把旧 App 移到 ~/Library/Application Support/Toolbox/backups/<name>-<timestamp>.app，
# 每个 App 只保留最近 3 份备份，避免无限增长。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="/Applications"
BACKUP_ROOT="$HOME/Library/Application Support/Toolbox/backups"
KEEP_BACKUPS=3

for app in ToolboxAgent ToolboxMain; do
  SRC="$ROOT/build/$app.app"
  TARGET="$DEST/$app.app"

  if [ ! -d "$SRC" ]; then
    echo "缺少 ${SRC}，请先运行 build-agent.sh / build-main.sh"
    exit 1
  fi

  pkill -f "$app.app/Contents/MacOS/$app" 2>/dev/null || true
  sleep 0.3

  # 覆盖前备份旧版；备份失败只告警，不阻塞安装。
  if [ -d "$TARGET" ]; then
    mkdir -p "$BACKUP_ROOT"
    STAMP="$(date +%Y%m%d-%H%M%S)"
    BACKUP="$BACKUP_ROOT/$app-$STAMP.app"
    if mv "$TARGET" "$BACKUP" 2>/dev/null; then
      echo "已备份旧版：$BACKUP"
    elif ditto "$TARGET" "$BACKUP" 2>/dev/null; then
      rm -rf "$TARGET"
      echo "已备份旧版（ditto）：$BACKUP"
    else
      echo "!! 备份旧版失败，继续安装"
    fi

    # 只保留最近 KEEP_BACKUPS 份（按修改时间倒序，第 4 份起删除）。
    if [ -d "$BACKUP_ROOT" ]; then
      ls -1dt "$BACKUP_ROOT/$app"-*.app 2>/dev/null | tail -n +"$((KEEP_BACKUPS + 1))" | while IFS= read -r old; do
        rm -rf "$old"
        echo "已清理旧备份：$old"
      done || true
    fi
  fi

  rm -rf "$TARGET"
  ditto "$SRC" "$TARGET"

  # 复制后清理扩展属性 / 旧签名，再重新 ad-hoc 签名，避免 codesign 报 detritus
  xattr -cr "$TARGET"
  rm -rf "$TARGET/Contents/_CodeSignature"
  codesign --force --deep --sign - --timestamp=none "$TARGET"
  codesign --verify --deep --strict "$TARGET"

  echo "已安装：$TARGET"
done
