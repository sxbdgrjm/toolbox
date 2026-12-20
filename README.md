<div align="center">

# 工具箱（Toolbox）

**macOS 常驻桌面 · 模块化悬浮工具箱**

`⌘⇧Space` 唤出悬浮面板：文本模板 / 快速启动 / 计算器 / 计时器 / 闹钟 / AI 助手，一个 App 搞定。

[![Release](https://img.shields.io/github/v/release/sxbdgrjm/toolbox?display_name=tag&label=release)](https://github.com/sxbdgrjm/toolbox/releases)
[![License](https://img.shields.io/badge/license-MIT-2ea44f.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20arm64-000000.svg)](#下载)
[![Downloads](https://img.shields.io/github/downloads/sxbdgrjm/toolbox/total)](https://github.com/sxbdgrjm/toolbox/releases)

<img src="docs/assets/preview-flat.png" width="480" alt="Toolbox 悬浮面板预览">

[下载最新版](#下载) · [当前能力](#当前能力状态可核对) · [写插件](#写一个插件) · [从源码构建](#30-秒上手)

</div>

> 常驻桌面的模块化工具箱：文本模板 / 快速启动 / 计算器 / 计时器 / 闹钟 / AI 助手都在一个面板里。
> 模板、启动项、计时器、闹钟和对话记录保存在本机；AI 对话与联网搜索只在你点「发送」时发送到你配置的服务商。

- **当前版本**：**v4.0.4**（2026-12-20）
- **技术栈**：Swift / SwiftUI / AppKit · 部署目标 macOS 14+ · 双进程（设置主 App + LSUIElement Agent）
- **主题**：扁平化 / 毛玻璃 / 自定义；展开态为**正方形**，边长 360–640（默认 428），不透明度、圆角可调
- **开源协议**：[MIT](LICENSE) · **变更记录**：[CHANGELOG.md](CHANGELOG.md) / [DEVLOG.md](DEVLOG.md)

---

## 下载

**[→ 下载最新版 v4.0.4（GitHub Releases）](https://github.com/sxbdgrjm/toolbox/releases/latest)**

| 文件 | 用途 |
|---|---|
| `Toolbox-4.0.4-macOS-arm64.zip` | 首次安装：解压后把 `Toolbox.app` 拖进「应用程序」 |
| `Toolbox-4.0.4.toolboxupdate.zip` | 旧版升级：设置 → 版本管理 → 导入升级包 |

**系统要求**：macOS 14 或更高 · Apple Silicon（arm64）。当前为 ad-hoc 签名、未公证；从互联网下载后首次打开如被 Gatekeeper 拦截，请右键 `Toolbox.app` →「打开」，或到「系统设置 → 隐私与安全性」点「仍要打开」。

> 首次使用自动粘贴前，请在「系统设置 → 隐私与安全性 → 辅助功能」中开启 **ToolboxAgent.app**（不是 Toolbox.app）。v4.0.4 起 helper 使用固定 `identifier "local.toolbox.agent"` 签名规则；如授权曾经失效，请用 设置 → 辅助功能 →「修复授权…」。

---

## 30 秒上手

```bash
cd /path/to/toolbox

# 开发运行（单一 App，内嵌 Agent helper）
./build-app.sh && ./run-app.sh

# 或覆盖安装到 /Applications
./build-app.sh && ./install-apps.sh
```

1. 先打开 **设置**，确认主题与模块开关；
2. `Toolbox.app` 会自动拉起内嵌 Agent，按 `⌘⇧Space` 唤出面板；
3. 第一次自动粘贴前，在「系统设置 → 隐私与安全性 → 辅助功能」勾选 `ToolboxAgent`；
4. 首页点模块卡片即可使用。

> 构建产物在 `build/`（软链到 `~/Library/Caches/ToolboxBuild`，避免 Desktop 的 Finder 元数据破坏签名）；安装的是一个 `Toolbox.app`（设置窗口 + `Contents/Library/Helper/ToolboxAgent.app` 内嵌 helper），ad-hoc 签名，不需要开发者账号。

---

## 当前能力（状态可核对）

| 能力 | 状态 | 入口 | 说明 / 验证 |
|---|---|---|---|
| 文本模板 | **已实现** | 面板首页 → 文本模板 | 新建/编辑/删除，支持分组，点「粘贴」插入 |
| 快速启动 | **已实现** | 面板首页 → 快速启动 | 网页 / 文件 / 文件夹，支持分组与行内编辑 |
| 计算器 | **部分实现** | 面板首页 → 计算器 | `+ - × ÷`、百分比、括号、小数、正负号；**无科学函数 / 单位换算** |
| 计时器 | **已实现** | 面板首页 → 计时器 | 秒表 + 倒计时，单调时钟计时；面板收起继续、跨重启恢复 |
| 闹钟 | **已实现** | 面板首页 → 闹钟 | 倒计时/定时、每周循环、自定义弹窗、系统通知兜底、稍后 5/10/15 分钟 |
| AI 助手 | **已实现** | 面板首页 → AI 助手 | 流式输出、Markdown、推理等级、联网搜索、停止/重试、最多 100 条对话 |
| 全局搜索 | **部分实现** | 面板内 `⌘F` 或点 🔍 | 模块 / 模板 / 启动项 / 主题 / 设置 / 收起；**不含闹钟、计时器** |
| 模块开关 | **已实现** | 主 App → 模块 / 面板「管理」 | 控制模块是否显示在首页 |
| 主题与尺寸 | **已实现** | 主 App → 主题 / 面板外观 | 三主题、强调色、边长（正方形单一尺寸）/不透明度/圆角 |
| AI Key 配置 | **已实现** | 悬浮窗 AI → 右上角齿轮 | Key 只存 Keychain；主 App 只读状态，点「在悬浮窗中配置」跳转 |
| 登录项 | **已实现** | 主 App → 数据与启动 | 「开机自动启动」开关（SMAppService） |
| 数据备份 | **已实现** | 主 App → 数据与启动 | 导出/导入 JSON（不含 API Key） |
| 剪贴板历史 | **未实现** | 无 | 规划中 |
| 插件 | **已实现** | 主 App → 插件 / 首页卡片 | 导入 `.toolboxplugin.zip` / `.zip` 插件包；22 种动作、自由布局、脚本/流程、自定义首页模块、原生 Swift 插件（dylib）、9 类权限、完全信任 |
| 版本管理与升级 | **已实现** | 主 App → 版本管理 / 导入升级包 | `.toolboxupdate.zip`；核心/插件/资源升级、声明式迁移、同 major 单步回滚、v5 大更新不可回滚 |

### 悬浮窗操作速查

| 操作 | 效果 |
|---|---|
| `⌘⇧Space` / 菜单栏 ▦ | 显示 / 隐藏面板 |
| 拖标题区 / 拖悬浮球 | 移动并记忆位置 |
| 拖右边缘 / 下边缘 / 右下角 | 调整正方形边长（宽高同步，悬停显示缩放光标），记忆尺寸 |
| 点关闭 / 点面板外 | 收成 56×56 窗口徽标 |
| 头部「管理」 | 开关模块显隐 |
| 头部「主题」 | 扁平化 → 毛玻璃 → 自定义 循环 |
| `⌘F` | 全局搜索；↑↓ 选择，Enter 打开，esc 返回 |
| 点「粘贴」 | 插入到唤起前的输入框，成功后收成球 |

---

## 与同类工具的差异

- **非激活悬浮面板**：唤出时不抢前台 App 焦点，点一下就能粘贴，不需要切窗口；
- **六个模块一体**：模板、启动、计算、计时、闹钟、AI 放在同一面板，不装六个 App；
- **纯本地优先**：模板/启动项/计时器/闹钟都在本机；AI 只在你点「发送」时才请求；
- **双进程**：关掉设置窗口，悬浮窗继续工作；
- **三主题 + 尺寸外观可调**：适配不同桌面与壁纸。

---

### 适合谁 / 不适合谁

**适合：**

- 每天大量复制粘贴，希望模板一键插入的人；
- 想要网页 / 文件 / 文件夹快速启动，但不想装大型启动器的人；
- 需要一个视觉化倒计时 / 闹钟 / AI 小面板的人。

**不适合：**

- 需要跨设备同步、团队共享模板的人；
- 需要插件生态、系统级剪贴板历史的人；
- 不能接受 AI 对话离开本机的人。

### 与 Raycast / Alfred 的取舍

本项目不是 Raycast / Alfred 的插件生态替代品。差异在于“非激活悬浮窗 + 六模块同屏 + 主题化外观”；代价是插件需要以 zip 导入、原生插件需完全信任后加载，且应用未公证。

## 写一个插件

插件是一个 **zip 包**：

```
MyPlugin.zip
├── plugin.json              # 根目录必需
├── scripts/main.swift       # 主程序（约定位置）
└── resources/...            # 任意资源，位置不限
```

1. 按 [插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md) / [插件协议](docs/PLUGIN-SPEC.md) 写 `plugin.json`、`scripts/main.swift` 和资源；
2. 把文件夹打成 zip（`.toolboxplugin.zip` / `.zip`）；
3. 主 App → **插件** →「导入插件包…」选择 zip；
4. 插件出现在首页卡片与设置页列表，可启用/停用、导出、删除；
5. 把整个 zip 发给别人，对方同样导入即可。

**自定义内容**：`plugin.json` 里的 `modules` 可以增加声明式首页模块；`native` 可以携带预编译 dylib，用 SwiftUI / AppKit 写真正的原生界面；原生插件更新后设置页会检测并询问是否重启。

**脚本与宿主修改**：包内 `scripts/main.swift` / Python / Shell 通过 `run_script` 运行；`postInstall` 安装脚本只在完全信任导入时执行，可用于编译 Swift、复制资源或修改宿主（`resignHost: true` 自动重新签名）。

**实用示例**（`docs/plugins/`，全部为 zip 包）：问候、HTTP 状态、JSON 工具、工作网址、稍后提醒、记一条、翻译、脚本包，以及自由布局 / 多动作 / 脚本链示例。先导入一个用起来，再改标题和 `text` 做自己的。

**被看见的方式**：首页插件卡片按「置顶 → 最近使用 → 名称」排序，右键卡片可置顶；全局搜索能搜到每个插件动作，回车直接进入插件页。

共 22 种动作，完整列表见 [docs/PLUGIN-SPEC.md](docs/PLUGIN-SPEC.md)（这是能力表，不代表插件能复刻内置模块）。变量 `{{字段}}`、`{{date}}`、`{{clipboard}}`、`{{output}}` 等会展开。网络、剪贴板、文件、应用、通知、朗读、快捷指令、Shell 都需要在 `permissions` 里声明；`open_url` 只允许 http/https/mailto，`shell` 执行前二次确认，`read_file` 由用户选文件，`write_file` 只能写插件自己的 output 目录。新插件导入后默认停用；`secret` 字段只存 Keychain。默认是标准安全模式；`network` 只允许公网 http(s)，`read_file` 需用户选文件、`write_file` 限插件 `output/`、`shell` 每次确认。导入时勾选「完全信任」或在设置页给单个插件授权后，才会放开任意文件路径、本机/内网 HTTP 与 Shell 确认；信任会在重新导入时清除。

## 权限与隐私

- **辅助功能**：仅用于合成 `⌘V` 实现自动粘贴；没有权限时降级为「仅复制」，不会静默失败；
- **剪贴板**：粘贴前快照原剪贴板，自动粘贴成功后约 1.5 秒恢复；仅复制/事件失败时保留文本供手动粘贴；
- **AI Key**：只存 Keychain（Data Protection），不写 JSON、不写日志、不经进程间通知传输；
- **AI 请求**：只在用户点击发送时发生；开启「联网搜索」会先调用 DeepSeek Search（按次计费，约 ¥5/1000 次，自 2026-11-01 起收费）；
- **无遥测、无账号**：不收集使用数据。

---

## 已知限制

- **未公证**：ad-hoc 签名、未走 Apple 公证，首次打开可能被 Gatekeeper 拦截（右键 →「打开」）；发布包目前只提供 arm64；
- **辅助功能授权**：首次安装需在「系统设置 → 辅助功能」中开启 `ToolboxAgent.app`，不是 `Toolbox.app`；v4.0.4 起使用固定 identifier designated requirement，之后更新 helper 不再因 cdhash 变化失效；如曾授权失效，请使用 设置 → 辅助功能 →「修复授权…」；
- **内置模块固定为六项**；插件可以添加声明式模块或原生 Swift 插件（完全信任后加载 dylib），但不能替换悬浮窗窗框/设置页本身；
- **计算器无科学函数/单位换算**；
- **全局搜索不含闹钟/计时器**；
- `docs/01–05` 是 2026-10-31 的**历史规划稿**，与当前实现不一致，实现以本 README、DEVLOG 与代码为准（已加历史稿标记）。

---

## 路线图与验证

| 版本 | 内容 | 状态 |
|---|---|---|
| v4.0.0 | 版本管理 / 升级包与回滚、原生 Swift 插件 SDK、插件安全审查修复 | 已发布 |
| v4.0.1 | 精简版本管理文案与弹窗，合并安装/回滚与重启操作 | 已发布 |
| v4.0.2 | 解决 ad-hoc 更新后辅助功能授权失效；授权修复入口；macOS 27 设置链接 | 已发布 |
| v4.0.3 | 修复 4.0.2 首次升级 helper 签名引导问题；清理旧 TCC 条目 | 已发布 |
| v4.0.4 | AI 气泡操作行不遮挡正文；ad-hoc 固定 identifier 签名规则，后续更新不再失效 | **当前版本** |
| v4.x | 通过升级包发布的小更新（同 major，可回滚） | 进行中 |
| v5.0.0 | 下一个大版本（安装后不可回滚） | 规划中 |

### 验证命令

```bash
# 构建单一 App
./build-app.sh

# 自检（预览图写入 .build/previews/）
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test

# 安装到 /Applications 并验证签名
./install-apps.sh
codesign --verify --deep --strict /Applications/Toolbox.app
```

自检当前覆盖：面板尺寸/主题、AI 会话隔离、旧数据迁移、闹钟过去时间、面板高度范围、粘贴结果文案、baseURL 校验、存储 schemaVersion 迁移。

---

## 升级包（v4.0.0 新增）

- 设置 → **版本管理**：显示当前版本、可回滚版本、导入升级包、回滚上一版；
- 设置 → 插件 →「导入插件 / 升级包…」：同一个 zip 入口，自动区分插件包与升级包；
- 升级包可更新 `Toolbox.app/Contents` 核心文件、插件包和资源，支持声明式数据迁移；
- v4.x 小更新可回滚到上一版（只保留最近一次回滚点）；v5.0.0 大更新不可回滚；
- 升级/回滚后需重启，自动结束设置 App 与 Agent 再重开；
- 规范与生成工具：[docs/UPGRADE-PACKAGE.md](docs/UPGRADE-PACKAGE.md) · `tools/make_update_package.py`；
- 示例与生成方式见 [UPGRADE-PACKAGE.md](docs/UPGRADE-PACKAGE.md)。

---

## 预览

| 扁平化 | 毛玻璃 | 自定义 |
|---|---|---|
| ![flat](docs/assets/preview-flat.png) | ![frosted](docs/assets/preview-frosted.png) | ![custom](docs/assets/preview-custom.png) |

| 闹钟 | 到点弹窗 | 编辑闹钟 |
|---|---|---|
| ![alarm](docs/assets/preview-alarm.png) | ![alarm-popup](docs/assets/preview-alarm-popup.png) | ![alarm-editor](docs/assets/preview-alarm-editor.png) |

| 全局搜索 | 文本模板 | 快速启动 |
|---|---|---|
| ![search](docs/assets/preview-search.png) | ![paste](docs/assets/preview-module-paste.png) | ![launcher](docs/assets/preview-module-launcher.png) |

| 计算器 | AI 助手 | 设置 |
|---|---|---|
| ![calc](docs/assets/preview-module-calculator.png) | ![ai](docs/assets/preview-module-ai.png) | ![settings](docs/assets/preview-settings.png) |

| 插件卡片 | 插件运行器 |
|---|---|
| ![plugin-home](docs/assets/preview-plugin-home.png) | ![plugin-runner](docs/assets/preview-plugin-runner.png) |

| 计时器 | 深色 / 加高 | 窗口徽标 |
|---|---|---|
| ![timer](docs/assets/preview-timer-frosted.png) | ![dark](docs/assets/preview-frosted-dark.png) | ![ball](docs/assets/preview-ball.png) |

---

## 工程结构

```
toolbox/
├── README.md
├── DEVLOG.md                 # 开发日志（长期维护入口）
├── project.yml               # Xcode 工程生成配置（开发用；统一 App 由 build-app.sh 组装）
├── Toolbox.xcodeproj
├── Apps/
│   ├── ToolboxAgent/         # LSUIElement 常驻 + 悬浮面板 + 六个模块 + 闹钟弹窗
│   ├── ToolboxMain/          # 设置窗口
│   └── Shared/               # Theme / DesignSystem / SharedKeys / Permissions / StoreFile
├── build/                    # 构建产物（gitignore；软链到 ~/Library/Caches/ToolboxBuild）
├── build-app.sh / run-app.sh
├── install-apps.sh
├── build-agent.sh / build-main.sh   # 分别编 helper / 设置（build-app 内部使用）
├── tools/                    # 宣传片等辅助脚本
└── docs/
    ├── history/              # 历史审查与归档（2026-11-21 代码审查）
    ├── research/             # 调研笔记
    ├── assets/               # 预览图
    └── 01–06*.md             # 早期规划稿（历史稿，勿作为实现依据）
```

### 双 App 通信

- 共享配置：`UserDefaults(suiteName: "local.toolbox.state")`
- 事件：`DistributedNotificationCenter`（显示/隐藏面板、主题变更、模块开关、Key 状态变更等）
- **密钥不经 IPC**：Key 只由 Agent 写入 Keychain，跨进程只通知「已变更」不携带密钥
- 数据文件：`~/Library/Application Support/Toolbox/modules/<module>/`，统一 `{"schemaVersion":1,"data":[...]}` 信封

---

## 反馈与贡献

- 发现问题：到 [Issues](https://github.com/sxbdgrjm/toolbox/issues) 提交，尽量附上 macOS 版本、Toolbox 版本和复现步骤；
- 想改代码：先看 [开发手册](docs/DEVELOPER-HANDBOOK.md) 和 [DEVLOG](DEVLOG.md)，fork 后提 Pull Request；
- 插件作者：直接读 [插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)，示例在 [docs/plugins](docs/plugins)。

## 开源协议

本项目使用 [MIT License](LICENSE)。可以自由使用、修改、分发和商用，请保留版权声明与许可声明。

---

## 文档索引

### 给工具箱源代码开发者（我们）

| 文档 | 内容 | 时效 |
|---|---|---|
| [DEVLOG.md](DEVLOG.md) | 时间线、决策、待办、发布检查单 | 持续更新 |
| [docs/DEVELOPER-HANDBOOK.md](docs/DEVELOPER-HANDBOOK.md) | **开发手册**：架构、数据、构建、内置模块、调试、发布 | 改代码必读 |
| [docs/06-visual-refresh.md](docs/06-visual-refresh.md) | 2026-11-07 视觉重设计说明 | 参考 |
| [docs/research/](docs/research/) | 面板焦点 / 粘贴 / Keychain / 模型差异调研 | 参考 |

### 给做插件的人

| 文档 | 内容 | 时效 |
|---|---|---|
| [docs/PLUGIN-AUTHORING-GUIDE.md](docs/PLUGIN-AUTHORING-GUIDE.md) | **插件开发手册**：zip 包、main.swift、动作/模块/宿主修改、分享 | 写插件先看 |
| [docs/PLUGIN-AUTHORING-GUIDE.docx](docs/PLUGIN-AUTHORING-GUIDE.docx) | **插件开发手册 Word 版**（排版好，可直接转发） | 发给插件开发者 |
| [docs/PLUGIN-SPEC.md](docs/PLUGIN-SPEC.md) | **插件协议 v1**：完整字段、动作、权限、版本策略 | 协议参考 |
| [docs/UPGRADE-PACKAGE.md](docs/UPGRADE-PACKAGE.md) | **升级包规范**：包结构、SHA-256、迁移、回滚规则 | 发布更新前看 |
| [CHANGELOG.md](CHANGELOG.md) | 版本变更记录 | 版本发布 |
| [docs/plugin-sdk/](docs/plugin-sdk/) | 原生插件 SDK 与编译说明 | 做原生插件 |
| [docs/plugins/](docs/plugins/) | 可导入的 zip 插件包示例 | 快速试导入 |

### 历史与归档

| 文档 | 内容 | 时效 |
|---|---|---|
| [docs/history/README.md](docs/history/README.md) | 2026-11-21 v0.3.0 代码审查归档与暂缓事项 | 历史快照 |
| [docs/history/2026-11-21-代码审查与产品优化建议.md](docs/history/2026-11-21-代码审查与产品优化建议.md) | 完整审查报告（P0/P1/P2、视觉与功能建议） | 历史快照 |
| [docs/01-architecture.md](docs/01-architecture.md) | 早期架构规划（双进程/窗口/粘贴/存储） | **历史稿** |
| [docs/02-plugin-protocol.md](docs/02-plugin-protocol.md) | 早期模块协议规划（未实现） | **历史稿** |
| [docs/03-mvp-plan.md](docs/03-mvp-plan.md) | 早期里程碑与验收 | **历史稿** |
| [docs/04-theme-and-motion.md](docs/04-theme-and-motion.md) | 早期主题与动效规划 | **历史稿** |
| [docs/05-ai-module-design.md](docs/05-ai-module-design.md) | 早期 AI 设计（零请求时代） | **历史稿** |
