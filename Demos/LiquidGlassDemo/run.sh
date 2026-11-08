#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
"$ROOT/build.sh"
pkill -f "LiquidGlassDemo.app/Contents/MacOS/LiquidGlassDemo" 2>/dev/null || true
open "$ROOT/build/LiquidGlassDemo.app"
echo "已启动（日志：/tmp/liquid-glass-demo.log）"
