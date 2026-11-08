# Toolbox 30s 宣传片

> 产物：`~/Desktop/Toolbox-宣传片-30s.mp4`（1920×1080 / 30fps / H.264 / 30s / 纯音效，无音乐）

## 特点

- 不做屏幕录制（当前环境录屏权限不可用），用**真实 UI 预览图 + 程序化动效**合成；
- 黑底、暖白文字、克制的排版与慢动效；
- 音频为**纯音效**（转场 whoosh / 键帽 click / 闹钟 chime），没有音乐；全部由脚本合成，无版权问题；
- 全部素材来自仓库 `docs/assets` 与 `Resources/AppIcon.icns`，可复现；
- 依赖 Pillow + numpy（音效合成）和 macOS 自带 AVFoundation（编码）；可用 `PYTHON_BIN=/path/to/python3` 指定解释器。

## 目录

```
tools/promo/
├── render_promo.py   # Pillow/numpy 逐帧渲染（900 帧）
├── make_sfx.py       # 纯音效设计 -> sfx.wav
├── encode.swift      # AVFoundation 编码 + 音轨混流
├── remux.swift       # 给 Keynote 导出的 m4v 混入音效
├── keynote.applescript # Keynote deck 模板（路径由脚本替换）
├── build_promo.sh    # 平滑动效版一键出片
├── build_keynote.sh  # Keynote 版一键出片
├── frames/           # 临时 PNG 帧（gitignore）
├── sfx.wav           # 音效（gitignore，可重新生成）
└── encode            # 编译后的编码器（gitignore）
```

## 两种出片方式

### A. 程序化 30s 宣传片（平滑动效）

```bash
./tools/promo/build_promo.sh
```

输出到桌面：`~/Desktop/Toolbox-宣传片-30s.mp4`。首次运行会编译编码器；不会自动覆盖已有视频，除非加 `--force`。

### B. Keynote 演示 + 导出（可编辑）

```bash
./tools/promo/build_keynote.sh
```

需要本机安装 Keynote（当前机器是 `/Applications/Keynote Creator Studio.app`，bundle id `com.apple.Keynote`）。输出：

- `~/Desktop/Toolbox-Keynote演示.key`：7 页、16:9、含演讲备注、自动放映；
- `~/Desktop/Toolbox-宣传片-Keynote版.mp4`：Keynote 导出的 30s 影片 + 纯音效。

Keynote 脚本在 `keynote.applescript`，页面/时长/备注可直接改；`build_keynote.sh` 会把绝对路径替换进去再跑 osascript。

## 分步

```bash
# 1) 关键帧 / 拼图预览
python3 tools/promo/render_promo.py --stills

# 2) 音效（无音乐）
python3 tools/promo/make_sfx.py

# 3) 编译编码器（只需一次）
swiftc -O tools/promo/encode.swift -o tools/promo/encode \
  -framework AVFoundation -framework CoreGraphics -framework ImageIO \
  -framework CoreVideo -framework Foundation

# 4) 全片帧
python3 tools/promo/render_promo.py --full

# 5) 编码 + 混音
tools/promo/encode tools/promo/frames "$HOME/Desktop/Toolbox-宣传片-30s.mp4" tools/promo/sfx.wav
```

## 改文案 / 时长

- 文案与时间线在 `render_promo.py` 的 `scene_*` 函数里，按 `local = t - 场景开始时间` 组织；
- 画布/时长在文件顶部 `W/H/FPS/DURATION`；
- 音效时间点在 `make_sfx.py` 里（转场 / 键帽 / 闹钟）；
- 改 UI 后先跑 `--stills` 看关键帧，再 `--full` 出片。
