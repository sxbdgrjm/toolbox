#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PROMO="$ROOT/tools/promo"
PY="${PYTHON_BIN:-python3}"
KEY="$HOME/Desktop/Toolbox-Keynote演示.key"
MOV="$HOME/Desktop/Toolbox-宣传片-Keynote版.mp4"
KEY_TMP="/tmp/toolbox-keynote.key"
MOV_TMP="/tmp/toolbox-keynote.m4v"
SCRIPT_TMP="/tmp/toolbox-keynote-build.applescript"

if [ -f "$KEY" ] && [ -f "$MOV" ] && [ "${1:-}" != "--force" ]; then
  echo "已存在：$KEY / $MOV（加 --force 覆盖）"
  exit 0
fi

if ! "$PY" -c 'import PIL, numpy' 2>/dev/null; then
  echo "需要 Pillow + numpy；可用 PYTHON_BIN=/path/to/python3 指定解释器" >&2
  exit 1
fi

cd "$ROOT"
mkdir -p "$PROMO"

echo "==> 关键帧"
"$PY" "$PROMO/render_promo.py" --stills --times 1.8,5.2,9.5,14.2,18.8,23.2,28.2 >/dev/null

if [ ! -f "$PROMO/sfx.wav" ]; then
  echo "==> 音效"
  "$PY" "$PROMO/make_sfx.py"
fi

if [ ! -x "$PROMO/remux" ]; then
  echo "==> 编译 remux"
  swiftc -O "$PROMO/remux.swift" -o "$PROMO/remux" -framework AVFoundation -framework Foundation
fi

echo "==> Keynote 生成 + 导出"
rm -f "$KEY_TMP" "$MOV_TMP"
sed -e "s#__PROMO__#$PROMO#g" \
    -e "s#__KEY_TMP__#$KEY_TMP#g" \
    -e "s#__MOVIE_TMP__#$MOV_TMP#g" \
    "$PROMO/keynote.applescript" > "$SCRIPT_TMP"
osascript "$SCRIPT_TMP"

echo "==> 混入音效"
"$PROMO/remux" "$MOV_TMP" "$PROMO/sfx.wav" "$MOV"
cp "$KEY_TMP" "$KEY"
rm -f "$KEY_TMP" "$MOV_TMP" "$SCRIPT_TMP"
echo "Keynote 工程：$KEY"
echo "Keynote 影片：$MOV"
