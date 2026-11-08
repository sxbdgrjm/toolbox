# 悬浮工具箱（macOS）· 项目规划与可运行原型

> 一个常驻桌面的模块化悬浮工具箱：按 `⌘⇧Space` 唤出，面板里装常用文本片段，点一下直接粘贴到当前输入框。
> 支持拖动、收缩成窗口徽标、弹簧展开、**扁平化 / 毛玻璃 / 自定义三主题**；面板高度可自定义（拖下边缘或设置滑杆），主 App 负责设置，关掉主 App 悬浮窗照常工作。
>
> 位置：`~/Desktop/toolbox` · 开发日志：[DEVLOG.md](DEVLOG.md)
> 技术栈：Swift 6 / SwiftUI / AppKit · 部署目标 macOS 14+ · 双进程（主 App + LSUIElement Agent）
> 状态：**双 App 可运行（M0 竖切 + M1 形态/主题）；Xcode 工程已重新生成（含全部源文件与 AVFoundation），`xcodebuild` 待接受 license 后验证**
> 视觉：**2026-11-07 二阶段** —— 三主题（扁平化 / 毛玻璃 / 自定义）+ 高度自定义 + AI Markdown/流式输出（见 [06-visual-refresh.md](docs/06-visual-refresh.md)）
> 最近更新：2026-11-08

---

## 现在就能跑

```bash
# 1) 悬浮窗 Agent（常驻，菜单栏图标）
./build-agent.sh && ./run-agent.sh

# 2) 主 App（设置窗口，普通 Dock 应用）
./build-main.sh && ./run-main.sh
```

两个脚本都自动做 ad-hoc 签名，**不需要开发者账号**；Xcode license 未接受时会自动回退到 Command Line Tools。

```bash
# 可选：覆盖安装到 /Applications（不备份旧版）
./build-agent.sh && ./build-main.sh && ./install-apps.sh
```

### 悬浮窗（Agent）能做什么

| 操作 | 效果 |
|---|---|
| `⌘⇧Space` | 显示 / 隐藏面板 |
| 拖标题区 / 拖悬浮球 | 移动并记忆位置 |
| 拖右边缘 / 下边缘 | 调整面板宽度 / 高度，记住尺寸 |
| 点头部 ⌃ / 点窗口徽标 | 弹簧收缩成 56×56 窗口徽标 / 展开 |
| 点面板外 | 收成窗口徽标 |
| 头部 🎨 | 扁平化 → 毛玻璃 → 自定义 循环切换，记忆主题 |
| 头部 🔍 / `⌘F` | 全局搜索：模块、模板、启动项、闹钟、常用操作；↑↓ 选择、Enter 打开、esc 返回 |
| 计时器 | 秒表（计次）/ 倒计时（快捷时长 + 自定义）；面板收起继续计时，倒计时到点弹窗提醒 |
| 闹钟到点 | 右上角从屏幕外滑入弹窗（背景 / 主图 / 标题 / 内容 / 提示音 / 停留时长都可定制）；时间可直接输入或步进，重复时自动隐藏日期，编辑页带弹窗实时预览 |
| 右键窗口徽标 | 展开 / 切主题 / 退出 |
| 点条目 | 粘贴到唤起前的输入框，成功后收成球 |

首次自动粘贴需在「系统设置 → 隐私与安全性 → 辅助功能」授权 `ToolboxAgent`。

### 主 App（设置）能做什么

- 三张主题预览卡：扁平化 / 毛玻璃 / 自定义，点击即实时换肤
- 自定义主题：6 套预设 + 渐变背景双色 + 圆角 / 不透明度 / 字体
- 面板尺寸：宽度 + **高度**滑杆（拖面板边缘也可），实时同步
- 强调色、模块开关、悬浮窗显隐（Agent 未运行时会自动拉起）、辅助功能入口
- 模板 / 启动项按最近使用排序（点过就前移）
- AI 设置：服务商预设（DeepSeek / OpenAI / Ollama / 自定义）、API 地址、模型、推理等级、联网搜索、Keychain Key、**连接测试**
- AI 对话内可直接切换「推理等级」（胶囊菜单，立即生效）

### 预览

| 扁平化 | 毛玻璃 | 自定义 |
|---|---|---|
| ![flat](docs/assets/preview-flat.png) | ![frosted](docs/assets/preview-frosted.png) | ![custom](docs/assets/preview-custom.png) |

| 闹钟 | 到点弹窗 | 新建 / 编辑闹钟 |
|---|---|---|
| ![alarm](docs/assets/preview-alarm.png) | ![alarm-popup](docs/assets/preview-alarm-popup.png) | ![alarm-editor](docs/assets/preview-alarm-editor.png) |

| 全局搜索 | 文本模板 | 快速启动 |
|---|---|---|
| ![search](docs/assets/preview-search.png) | ![paste](docs/assets/preview-module-paste.png) | ![launcher](docs/assets/preview-module-launcher.png) |

| 计算器 | AI 助手（Markdown / 流式） | 主 App 设置 |
|---|---|---|
| ![calc](docs/assets/preview-module-calculator.png) | ![ai](docs/assets/preview-module-ai.png) | ![settings](docs/assets/preview-settings.png) |

| 计时器（秒表 / 倒计时） |
|---|
| ![timer](docs/assets/preview-timer-frosted.png) |

| 深色 / 加高 | Markdown 渲染细节 | 窗口徽标（扁平化 / 毛玻璃 / 自定义） |
|---|---|---|
| ![dark](docs/assets/preview-frosted-dark.png) ![tall](docs/assets/preview-frosted-tall.png) | ![markdown](docs/assets/preview-markdown.png) | ![ball-flat](docs/assets/preview-ball-flat.png) ![ball](docs/assets/preview-ball.png) ![ball-custom](docs/assets/preview-ball-custom.png) |

### 30 秒宣传片

- 平滑动效版：`~/Desktop/Toolbox-宣传片-30s.mp4`（1920×1080 / 30fps / 纯音效）
- Keynote 版：`~/Desktop/Toolbox-宣传片-Keynote版.mp4` + 可编辑工程 `~/Desktop/Toolbox-Keynote演示.key`
- 生成脚本：`tools/promo/`（Pillow 逐帧 + AVFoundation；Keynote 版用 AppleScript 生成并导出）
- 一键重建：`./tools/promo/build_promo.sh --force` / `./tools/promo/build_keynote.sh --force`


## Xcode 工程

已用 `xcodegen` 生成 `Toolbox.xcodeproj`（`project.yml` 是唯一事实来源，改工程配置改它再重新生成）：

```bash
# 接受 license（只需一次，需要你的密码）
sudo xcodebuild -license accept

# 打开工程
open Toolbox.xcodeproj
# Schemes: ToolboxAgent / ToolboxMain，签名用 "Sign to Run Locally"（当前是 ad-hoc 配置）
```

生成命令：

```bash
# 本机已保留 .tools/xcodegen；新机器可 brew install xcodegen 后直接执行 xcodegen generate
.tools/xcodegen/xcodegen/bin/xcodegen generate --spec project.yml
```

结构：

```
DEVLOG.md             # 开发日志（长期维护入口）
Apps/
├── ToolboxAgent/     # LSUIElement 常驻，悬浮面板
│   ├── Sources/      # 面板、窗口徽标、模块页（含计时器 / 闹钟）、Markdown、流式 AI、自检
│   └── Info.plist    # LSUIElement=YES
├── ToolboxMain/      # 主 App（设置窗口）
│   ├── Sources/      # SwiftUI 设置界面
│   └── Info.plist
└── Shared/           # 双 target 共享
    ├── SharedKeys.swift   # UserDefaults suite + 通知名
    ├── Theme.swift        # ThemeKind / ThemeTokens / 自定义主题配置
    ├── DesignSystem.swift # IconTile / cardSurface / PillButton 等构件
    └── Permissions.swift  # 辅助功能检测
```

双 App 通信（MVP 简化版，后续换 XPC）：

- 共享配置：`UserDefaults(suiteName: "local.toolbox.state")`
- 事件：`DistributedNotificationCenter`（`local.toolbox.showPanel` / `local.toolbox.themeChanged`）

> 已验证：Agent 自检通过、收缩/展开动画尺寸正确（56×56 ↔ 340×320）、主 App 设置窗口能启动（560×708）。
> 待验证：`xcodebuild` 构建双 target（被 license 拦住，接受后即可跑）。

---

## 文档索引

| 文档 | 内容 | 什么时候读 |
|---|---|---|
| [DEVLOG.md](DEVLOG.md) | **开发日志**：时间线、决策记录、维护约定、待办/路线图 | 每次开发前后 |
| [01-architecture.md](docs/01-architecture.md) | 双进程、窗口/焦点、粘贴链路、存储、安全、工程结构 | **先读** |
| [02-plugin-protocol.md](docs/02-plugin-protocol.md) | 模块协议、Manifest、能力声明、四模块契约 | 写模块前 |
| [03-mvp-plan.md](docs/03-mvp-plan.md) | M0~M7 里程碑、验收、测试矩阵、发布清单 | 排期与执行 |
| [04-theme-and-motion.md](docs/04-theme-and-motion.md) | 三层 token、三套主题、弹簧动画、性能降级 | 调质感时 |
| [05-ai-module-design.md](docs/05-ai-module-design.md) | AI 接口占位清单 + v1.1 完整设计 | 做 AI 时 |
| [06-visual-refresh.md](docs/06-visual-refresh.md) | **2026-11-07 视觉重设计**：token 分层、主题差异、各处改动、验证方式 | 调 UI / 改美术时 |
| [research/01-mac-native-notes.md](docs/research/01-mac-native-notes.md) | 面板焦点、粘贴、热键、常驻、Keychain 调研 | 遇坑时查 |
| [research/02-llm-providers.md](docs/research/02-llm-providers.md) | DeepSeek / OpenAI / Anthropic / Gemini / Ollama 差异 | 接模型前 |
| [research/03-theme-motion.md](docs/research/03-theme-motion.md) | 动效深度笔记（SDK 核对、参数、坑） | 调动画时 |

---

## 已拍板的核心决策

1. **双进程**：`ToolboxMain`（设置，可退出）+ `ToolboxAgent`（LSUIElement 常驻，悬浮窗）。
2. **分发**：非沙盒 + ad-hoc / Developer ID，自用优先；上架 App Store 留作 v2 评估。
3. **面板**：`NSPanel`（`.nonactivatingPanel`）+ `orderFrontRegardless`，不抢前台焦点；自研 `CADisplayLink` 弹簧动画。
4. **粘贴**：优先 AX 直写 → 剪贴板 + 合成 ⌘V → 仅复制；剪贴板按 `changeCount` 校验后还原。
5. **模块协议**：`ToolboxModule` + Manifest 能力声明，未声明能力对应服务为 `nil`；MVP 静态注册。
6. **存储**：配置/数据用版本化 JSON；缓存文件 + LRU；数据量大再上 SQLite。
7. **密钥**：Keychain（Data Protection Keychain + access group），密钥不经 IPC。
8. **AI**：MVP 只留接口（协议 + 设置骨架 + Keychain 通路），**不发起任何请求**；完整能力 v1.1。
9. **主题**：三主题 —— 扁平化（纯色表面）/ 毛玻璃（系统 `NSVisualEffectView` + 薄白雾）/ 自定义（预设 + 渐变 + 圆角 + 字体）。
10. **主 App 不隐藏 Dock 图标**；AI 入口常驻可见、不折叠、不做隐藏开关。

---

## 下一步

1. **接受 Xcode license**，用 `xcodebuild` 验证双 target 构建（我可以立刻跑）。
2. **粘贴数据落盘**：`modules/com.toolbox.paste/data.json`，分区 + 增删改，替换硬编码示例。
3. **登录项常驻**：Agent 嵌入主 App `Contents/Library/LoginItems` + `SMAppService.loginItem`。
4. **个性化补全**：更多自定义主题预设、动画参数、窄条形态。
5. **AI 能力**：✅ 已接入 Markdown 渲染、流式输出、停止/重试/复制、服务商预设与连接测试。
6. **搜索与最近使用**：✅ 全局搜索（模块/模板/启动项/操作，键盘导航）+ 模板/启动项按最近使用排序。

---

## 待确认

1. 部署目标是否只支持 macOS 26+？（建议 14+）
2. "Libra 风格"有具体参考吗？当前按"柔和玻璃 + 低饱和 + 大圆角 + 衬线标题"解释。
3. 悬浮窗是否需要常驻菜单栏图标？（当前有，作为应急入口）
4. AI 每日预算与确认阈值（v1.1 实现时生效，建议 ¥5/天、¥0.10/次）。
5. 是否需要"仅本机使用"的明确隐私说明（默认无遥测、无账号、数据本地）。

---

## 目录

```
old-workspace/
├── README.md
├── project.yml                 # xcodegen 工程定义
├── Toolbox.xcodeproj           # 生成的 Xcode 工程
├── Apps/                       # 双 App + 共享代码
├── build/                      # ad-hoc 构建产物（gitignore）
├── build-agent.sh / run-agent.sh
├── build-main.sh  / run-main.sh
└── docs/                       # 规划文档 + research + assets
```
