#!/bin/bash
# 兼容入口：Agent 已合并进 Toolbox.app，启动统一 App。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
echo "Agent 已合并进 Toolbox.app；启动统一 App…"
exec "$ROOT/run-app.sh"
