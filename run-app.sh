#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/build/Toolbox.app"

if [ ! -d "$APP" ]; then
  "$ROOT/build-app.sh"
fi

pkill -f "Toolbox.app/Contents/MacOS/Toolbox" 2>/dev/null || true
pkill -f "Toolbox.app/Contents/Library/Helper/ToolboxAgent.app" 2>/dev/null || true
sleep 0.3
open "$APP"
echo "已启动 Toolbox.app（设置 + 内嵌 Agent）。"
