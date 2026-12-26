#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/Toolbox.app"

if [ ! -d "$APP" ]; then
  "$ROOT/build-app.sh"
fi

# 按 bundle id 通过 NSRunningApplication 退出旧实例（不使用未锚定的 pkill -f），
# 轮询直到进程为空（带超时）；超时只结束确认过的 PID。
running_toolbox_pids() {
  local jxa
  jxa="$(/usr/bin/osascript -l JavaScript -e 'ObjC.import("AppKit"); var ids=["local.toolbox.main","local.toolbox.agent"]; var out=[]; for (var i=0;i<ids.length;i++){ var arr=$.NSRunningApplication.runningApplicationsWithBundleIdentifier($(ids[i])); for (var j=0;j<arr.count;j++){ var a=arr.objectAtIndex(j); if (!a.terminated) out.push(a.processIdentifier); } } out.join(" ");' 2>/dev/null || true)"
  # C26-13：osascript 失败时用可执行文件完整路径锚定的 ps 兜底（仍不按进程名误杀其它同名程序）。
  local extra
  extra="$(ps -axo pid=,command= | awk -v a="$APP/Contents/MacOS/Toolbox" -v b="$APP/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent" -v c="/Applications/Toolbox.app/Contents/MacOS/Toolbox" -v d="/Applications/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent" '{ pid=$1; $1=""; sub(/^[[:space:]]+/, ""); if ($0==a || $0==b || $0==c || $0==d) print pid }' | tr '\n' ' ')"
  printf '%s %s\n' "$jxa" "$extra" | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//'
}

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

stop_running_toolbox 8 || {
  echo "!! 仍有 Toolbox 进程未退出，已取消启动。"
  exit 1
}
open "$APP"
echo "已启动 Toolbox.app（设置 + 内嵌 Agent）。"
