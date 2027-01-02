#!/bin/bash
# 安装单一 Toolbox.app：先在 /Applications 暂存目录复制并验签，成功后再切换；
# 旧版备份失败时保留旧版并退出；任何一步失败都会恢复旧版。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
DEST="/Applications"
SRC="$ROOT/build/Toolbox.app"
TARGET="$DEST/Toolbox.app"
# 旧应用保留供恢复，避免 Spotlight 将副本列为可启动的应用。
BACKUP_ROOT="$HOME/Library/Application Support/Toolbox/backups/installs.noindex"
STAMP="$(date +%Y%m%d-%H%M%S)"
PB=/usr/libexec/PlistBuddy

STAGING=""
BACKUP_DIR=""
TARGET_BACKED_UP=0
INSTALL_DONE=0
MOVED_BACKUPS=()

if [ ! -d "$SRC" ]; then
  echo "缺少 ${SRC}，请先运行 ./build-app.sh"
  exit 1
fi

# 按 bundle id 通过 NSRunningApplication 列出进程（不使用未锚定的 pkill -f）；
# 再叠加精确进程名（-x，不是整条命令行）作为兜底，只匹配本用户的 Toolbox / ToolboxAgent。
running_toolbox_pids() {
  local jxa
  jxa="$(/usr/bin/osascript -l JavaScript -e 'ObjC.import("AppKit"); var ids=["local.toolbox.main","local.toolbox.agent"]; var out=[]; for (var i=0;i<ids.length;i++){ var arr=$.NSRunningApplication.runningApplicationsWithBundleIdentifier($(ids[i])); for (var j=0;j<arr.count;j++){ var a=arr.objectAtIndex(j); if (!a.terminated) out.push(a.processIdentifier); } } out.join(" ");' 2>/dev/null || true)"
  # C26-13：osascript 失败时用可执行文件完整路径锚定的 ps 兜底（仍不按进程名误杀其它同名程序）。
  local extra
  extra="$(ps -axo pid=,command= | awk -v a="/Applications/Toolbox.app/Contents/MacOS/Toolbox" -v b="/Applications/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent" '{ pid=$1; $1=""; sub(/^[[:space:]]+/, ""); if ($0==a || $0==b) print pid }' | tr '\n' ' ')"
  printf '%s %s\n' "$jxa" "$extra" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'
}

# 按 bundle id 礼貌退出并轮询直到进程为空（带超时）；超时只结束上面确认过的 PID。
stop_running_toolbox() {
  local timeout="${1:-8}"
  local pids deadline
  /usr/bin/osascript -l JavaScript -e 'ObjC.import("AppKit"); var ids=["local.toolbox.main","local.toolbox.agent"]; for (var i=0;i<ids.length;i++){ var arr=$.NSRunningApplication.runningApplicationsWithBundleIdentifier($(ids[i])); for (var j=0;j<arr.count;j++){ var a=arr.objectAtIndex(j); if (!a.terminated) a.terminate; } } "ok";' >/dev/null 2>&1 || true
  deadline=$((SECONDS + timeout))
  while [ "$SECONDS" -lt "$deadline" ]; do
    pids="$(running_toolbox_pids)"
    [ -z "$pids" ] && return 0
    sleep 0.2
  done
  pids="$(running_toolbox_pids)"
  if [ -n "$pids" ]; then
    echo "!! Toolbox 进程未在 ${timeout}s 内退出，强制结束：$pids" >&2
    kill $pids 2>/dev/null || true
    sleep 0.5
    pids="$(running_toolbox_pids)"
    if [ -n "$pids" ]; then
      kill -9 $pids 2>/dev/null || true
      sleep 0.2
    fi
  fi
  [ -z "$(running_toolbox_pids)" ]
}

restore_backups() {
  local entry orig backup
  for entry in "${MOVED_BACKUPS[@]:-}"; do
    [ -n "$entry" ] || continue
    orig="${entry%%|*}"
    backup="${entry#*|}"
    if [ -e "$backup" ] && [ ! -e "$orig" ]; then
      if ! mv "$backup" "$orig" 2>/dev/null; then
        ditto "$backup" "$orig" 2>/dev/null || echo "!! 无法恢复旧版：${orig}（备份保留在 ${backup}）" >&2
      fi
    fi
  done
  MOVED_BACKUPS=()
}

on_exit() {
  local status=$?
  if [ "$status" -ne 0 ] && [ "$INSTALL_DONE" -ne 1 ]; then
    echo "!! 安装失败，正在恢复旧版…" >&2
    # 只有旧 TARGET 已被移走时才清理 TARGET（此时它可能是本次写入一半的新版）。
    if [ "$TARGET_BACKED_UP" = 1 ]; then
      rm -rf "$TARGET" 2>/dev/null || true
    fi
    restore_backups
  fi
  if [ -n "$STAGING" ]; then
    rm -rf "$STAGING" 2>/dev/null || true
  fi
  exit "$status"
}
trap on_exit EXIT

# 1) 停止正在运行的旧版。
stop_running_toolbox 8 || {
  echo "!! 仍有 Toolbox 进程未退出，已取消安装。"
  exit 1
}

# 2) 在 /Applications 内的暂存目录复制并验签；此阶段旧版完全不动。
STAGING="$(mktemp -d "$DEST/.toolbox-install.XXXXXX")"
STAGED="$STAGING/Toolbox.app"
ditto "$SRC" "$STAGED"
xattr -cr "$STAGED" 2>/dev/null || true
STAGED_HELPER="$STAGED/Contents/Library/Helper/ToolboxAgent.app"
if [ ! -d "$STAGED_HELPER" ]; then
  echo "!! 新包缺少内嵌 Agent helper：$STAGED_HELPER"
  exit 1
fi
rm -rf "$STAGED/Contents/_CodeSignature" "$STAGED_HELPER/Contents/_CodeSignature"
for attempt in 1 2 3; do
  if codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.agent"' "$STAGED_HELPER" 2>/dev/null \
     && codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.main"' "$STAGED" 2>/dev/null; then
    break
  fi
  echo "!! 签名失败，清理 xattr 重试 ($attempt/3)" >&2
  find "$STAGED" -exec xattr -c {} + 2>/dev/null || true
  if [ "$attempt" = 3 ]; then
    codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.agent"' "$STAGED_HELPER"
    codesign --force --sign - --timestamp=none \
      --requirements '=designated => identifier "local.toolbox.main"' "$STAGED"
  fi
done
codesign --verify --deep --strict "$STAGED"
if ! codesign -d -r- "$STAGED_HELPER" 2>&1 | grep -q 'identifier "local.toolbox.agent"'; then
  echo "!! helper designated requirement 不是 identifier 固定规则"
  exit 1
fi
echo "新版本已复制并验签：v$("$PB" -c "Print :CFBundleShortVersionString" "$STAGED/Contents/Info.plist")"

# 3) 备份旧版：备份失败立即中止并恢复已移动的旧版，绝不再 rm -rf 旧版。
mkdir -p "$BACKUP_ROOT"
BACKUP_DIR="$(mktemp -d "$BACKUP_ROOT/$STAMP-XXXXXX")"
echo "旧版备份目录：$BACKUP_DIR"
for old in "$TARGET" "$DEST/ToolboxAgent.app" "$DEST/ToolboxMain.app"; do
  if [ -d "$old" ]; then
    backup="$BACKUP_DIR/$(basename "$old")"
    if mv "$old" "$backup" 2>/dev/null; then
      MOVED_BACKUPS+=("$old|$backup")
    elif ditto "$old" "$backup" 2>/dev/null && [ -d "$backup" ] && rm -rf "$old" 2>/dev/null; then
      MOVED_BACKUPS+=("$old|$backup")
    else
      echo "!! 备份旧版失败：${old}（已中止安装并恢复原状）" >&2
      rm -rf "$backup" 2>/dev/null || true
      exit 1
    fi
    if [ "$old" = "$TARGET" ]; then
      TARGET_BACKED_UP=1
    fi
  fi
done

# 4) 旧版已备份、新版已验签：同卷原子改名切换。
mv "$STAGING/Toolbox.app" "$TARGET"
INSTALL_DONE=1

echo "已安装：${TARGET}（单一 App，内嵌 Agent helper）"
open "$TARGET"
