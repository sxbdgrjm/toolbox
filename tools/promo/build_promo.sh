#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PROMO="$ROOT/tools/promo"
PY="${PYTHON_BIN:-python3}"
OUT="${1:-$HOME/Desktop/Toolbox-宣传片-30s.mp4}"

if [ -f "$OUT" ] && [ "${2:-}" != "--force" ]; then
  echo "已存在：$OUT（加 --force 覆盖）"
  exit 0
fi

if ! "$PY" -c 'import PIL, numpy' 2>/dev/null; then
  echo "需要 Pillow + numpy；可用 PYTHON_BIN=/path/to/python3 指定解释器" >&2
  exit 1
fi

cd "$ROOT"
mkdir -p "$PROMO/frames"

if [ ! -x "$PROMO/encode" ]; then
  echo "==> 编译编码器"
  swiftc -O "$PROMO/encode.swift" -o "$PROMO/encode" \
    -framework AVFoundation -framework CoreGraphics -framework ImageIO \
    -framework CoreVideo -framework Foundation
fi

if [ ! -f "$PROMO/score.wav" ]; then
  echo "==> 生成配乐"
  "$PY" "$PROMO/make_audio.py"
fi

echo "==> 渲染帧"
"$PY" "$PROMO/render_promo.py" --full

echo "==> 编码 + 混音"
"$PROMO/encode" "$PROMO/frames" "$OUT" "$PROMO/score.wav"
rm -rf "$PROMO/frames"
echo "完成：$OUT"
