#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/ToolboxMain.app"

if [ ! -d "$APP" ]; then
  "$ROOT/build-main.sh"
fi

pkill -f "ToolboxMain.app/Contents/MacOS/ToolboxMain" 2>/dev/null || true
open "$APP"
echo "已启动主 App（设置窗口）。"
echo "· 主题切换会实时通知悬浮窗"
echo "· 「显示悬浮窗」需要 Agent 正在运行：./run-agent.sh"
