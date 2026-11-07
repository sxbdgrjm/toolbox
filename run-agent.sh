#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/ToolboxAgent.app"

if [ ! -d "$APP" ]; then
  "$ROOT/build-agent.sh"
fi

pkill -f "ToolboxAgent.app/Contents/MacOS/ToolboxAgent" 2>/dev/null || true

if [ "${1:-}" = "--foreground" ]; then
  exec "$APP/Contents/MacOS/ToolboxAgent"
else
  open "$APP"
  echo "已启动 Agent。"
  echo "· ⌘⇧Space 显示/隐藏"
  echo "· 点悬浮球展开，拖标题区移动"
  echo "· 主 App：先运行 build-main.sh（需要 Xcode 命令行工具链）"
fi
