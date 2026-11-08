# Toolbox 30s 宣传片

> 产物：`~/Desktop/Toolbox-宣传片-30s.mp4`（1920×1080 / 30fps / H.264 / 30s / 立体声配乐）

## 特点

- 不做屏幕录制（当前环境录屏权限不可用），用**真实 UI 预览图 + 程序化动效**合成；
- 黑底、暖白文字、克制的排版与慢动效；
- 配乐是**本脚本原创合成**的极简氛围乐，无第三方采样/版权问题；
- 全部素材来自仓库 `docs/assets` 与 `Resources/AppIcon.icns`，可复现；
- 依赖 Pillow + numpy（配乐合成）和 macOS 自带 AVFoundation（编码）；可用 `PYTHON_BIN=/path/to/python3` 指定解释器。

## 目录

```
tools/promo/
├── render_promo.py   # Pillow/numpy 逐帧渲染（900 帧）
├── make_audio.py     # 30s 原创配乐 -> score.wav
├── encode.swift      # AVFoundation 编码 + 音轨混流
├── build_promo.sh    # 一键渲染（见下）
├── frames/           # 临时 PNG 帧（gitignore）
├── score.wav         # 配乐（gitignore，可重新生成）
└── encode            # 编译后的编码器（gitignore）
```

## 一键生成

```bash
./tools/promo/build_promo.sh
```

输出到桌面。首次运行会编译编码器；不会自动覆盖已有视频，除非加 `--force`。

## 分步

```bash
# 1) 关键帧 / 拼图预览
python3 tools/promo/render_promo.py --stills

# 2) 配乐
python3 tools/promo/make_audio.py

# 3) 编译编码器（只需一次）
swiftc -O tools/promo/encode.swift -o tools/promo/encode \
  -framework AVFoundation -framework CoreGraphics -framework ImageIO \
  -framework CoreVideo -framework Foundation

# 4) 全片帧
python3 tools/promo/render_promo.py --full

# 5) 编码 + 混音
tools/promo/encode tools/promo/frames "$HOME/Desktop/Toolbox-宣传片-30s.mp4" tools/promo/score.wav
```

## 改文案 / 时长

- 文案与时间线在 `render_promo.py` 的 `scene_*` 函数里，按 `local = t - 场景开始时间` 组织；
- 画布/时长在文件顶部 `W/H/FPS/DURATION`；
- 配乐的和弦、旋律、音效在 `make_audio.py` 的 `chords` / `motif` / `plucks` 里；
- 改 UI 后先跑 `--stills` 看关键帧，再 `--full` 出片。
