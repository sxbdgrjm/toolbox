<div align="center">

[简体中文](README.md) · [English](README.en.md)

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

> **AI 生成声明**：本项目代码、文档、脚本与预览图主要由 AI 编程助手（DeepSeek、GPT）生成/辅助编写，经作者审阅、测试与修改。详见 [AI-DISCLOSURE.md](AI-DISCLOSURE.md)；第三方组件与素材见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

- **当前版本**：**v4.2.0**（2027-01-02 正式版）
- **版本通道**：正式版 `vx.y.z`；测试版 `vx.y.z-beta.xx`（`xx` 为 `01`–`99` 两位序号，如 `v4.3.0-beta.01`）
- **技术栈**：Swift / SwiftUI / AppKit · 部署目标 macOS 14+ · 双进程（设置主 App + LSUIElement Agent）
- **主题**：扁平化 / 毛玻璃 / 自定义；展开态为**正方形**，边长 360–640（默认 428），不透明度、圆角可调
- **界面语言**：简体中文 / English（设置 → 通用 → 语言，重启后生效）
- **开源协议**：[MIT](LICENSE) · **变更记录**：[CHANGELOG.md](CHANGELOG.md)

---

## 下载

**[→ 下载最新版 v4.2.0（GitHub Releases）](https://github.com/sxbdgrjm/toolbox/releases/latest)**

| 文件 | 用途 |
|---|---|
| `Toolbox-4.2.0-macOS-arm64.zip` | 首次安装：解压后把 `Toolbox.app` 拖进「应用程序」 |
| `Toolbox-4.2.0.toolboxupdate.zip` | 旧版升级：支持从 v4.1.0 及 v4.2.0 各 Beta 在应用内更新或手动导入 |
| `SHA256SUMS.txt` | 两个 zip 的 SHA-256 校验值 |

**系统要求**：macOS 14 或更高 · Apple Silicon（arm64）。当前为 ad-hoc 签名、未公证；从互联网下载后首次打开如被 Gatekeeper 拦截，请右键 `Toolbox.app` →「打开」，或到「系统设置 → 隐私与安全性」点「仍要打开」。

### 历史 Beta 测试版（v4.2.0-beta.10）

> **v4.2.0 正式版已发布**：Beta 1～10 用户可在应用内升级到 4.2.0（同核心正式版优先于 Beta）；以下 Beta 资产保留作历史记录。

**[→ 查看 Beta v4.2.0-beta.10（GitHub Pre-release，已归档）](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0-beta.10)**

| 文件 | 用途 |
|---|---|
| `Toolbox-4.2.0-beta.10-macOS-arm64.zip` | **首次进入 Beta 请用这个**：解压后把 `Toolbox.app` 拖进「应用程序」覆盖安装（用户数据与设置保留） |
| `Toolbox-4.2.0-beta.10.toolboxupdate.zip` | 供 Beta 1～Beta 9 用户在应用内更新或手动导入。同版本早期本地候选包请用完整 App 覆盖 |
| `SHA256SUMS.txt` | 两个 zip 的 SHA-256 校验值 |

- **v4.1.0 及更早版本不识别 `x.y.z-beta.xx` 版本号，也不会自动检查 Pre-release**：首次进入 Beta 需用完整 App zip 手动覆盖安装；安装好支持 Beta 的版本后，后续 Beta 更新可在应用内完成；
- Beta Release 在 GitHub 标为 **Pre-release**，不会占用 `/releases/latest`；未开启测试版的正式版用户不会收到 Beta；
- 设置 → 版本管理 → **接收 Beta 测试版更新** 开关：Beta 版本首次启动默认开启，正式版默认关闭；开启后会读取 Pre-release 并按版本号选择最高可用版本（同核心版本正式版高于 Beta）；
- Beta 仅用于测试，可能包含未完成功能；遇到问题请在「设置 → 诊断日志」筛选并复制相关记录，检查隐私后再附到 GitHub Issues。

> 首次使用自动粘贴前，请在「系统设置 → 隐私与安全性 → 辅助功能」中开启 **ToolboxAgent.app**（不是 Toolbox.app）。v4.0.4 起 helper 使用固定 `identifier "local.toolbox.agent"` 签名规则；如授权曾经失效，请用 设置 → 通用 → 辅助功能 →「修复授权…」。

> **ad-hoc 签名边界**：当前没有 Apple Developer 证书，主 App / helper 和 XPC 监听端只能校验 `identifier "local.toolbox.main"` / `"local.toolbox.agent"`（C25-06）。本机任何 ad-hoc 签名且 bundle id 相同的程序都可能满足该要求；请只从本项目 GitHub Release 获取 App。需要更强隔离时，应使用固定签名证书，或在本地 IPC 叠加 audit token / PID 校验。

### v4.2.0 正式版更新

- **设置**：八个分类、跟随系统浅色/深色外观；首页布局可拖动内置模块、置顶、自定义图标颜色与恢复默认布局；新应用图标。
- **文本模板**：支持日期、时间、剪贴板与命名填空；复制保留原文，剪贴板内容需确认且不保存填空。
- **计算器**：标准/科学/单位换算/最近 50 条历史。
- **悬浮球**：滚轮选模块、点击打开、右键直达，支持左右贴边自动隐藏。
- **诊断日志**：可筛选、搜索、复制、清空；详细诊断默认关闭，提供隐私过滤、密钥脱敏、后台串行写入与异常行原文隐藏。
- **更新与英文**：GitHub Beta 通道与 Release Atom 限流兜底；更新/回滚/插件/闹钟/设置支持中英文；用户输入、模板、对话、插件内容保持原样，英文界面搜索支持内置模块英文名。
- 自检：主 App 中英文各 18 张设置预览通过；Agent 自检 60 项（中英文均通过）。逐项记录见 [CHANGELOG.md](CHANGELOG.md)。

### v4.2.0-beta.10 测试版更新

- 悬浮窗补充闹钟、计时器、快捷方式、粘贴、AI、联网搜索、插件运行器和 Markdown 复制菜单的英文提示。闹钟的星期、日期和倒计时跟随界面语言。
- 插件脚本、GitHub 更新、安装包校验、回滚和重启错误支持中英文，保留文件名、退出码与 HTTP 状态码。已有模板、对话和用户输入保持原样。
- 日志增加对 `accessKey`、`authKey` 及其大小写、空格、下划线和连字符变体的脱敏。详细诊断默认关闭，异常行仍隐藏原文，原生插件仍只接受四个固定事件。

### v4.2.0-beta.09 测试版更新

- 补全英文设置中的插件导入确认、权限说明、信任与删除、数据备份、辅助功能修复和主题预设提示。保留系统浅色与深色外观。
- 详细诊断改为后台串行写入。旧版或不完整的记录在列表中显示警告，复制时也只保留提示。新增对 `secret_key`、`privateKey` 和 `key` 的脱敏。
- 原生插件可上报四种固定事件，详见[插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)。其他文本会被丢弃。插件 HTTP 请求在超时边界成功时，日志按实际结果记录。

[诊断日志](docs/assets/beta9-settings-logs.png) · [英文深色界面](docs/assets/beta9-settings-logs-dark-en.png)

### v4.2.0-beta.08 测试版更新

设置窗口恢复标准 macOS 标题栏、侧栏列表和分组表单。八个页面跟随系统浅色与深色外观，按钮、分段选择器和文本框使用系统控件。悬浮窗仍可独立选择扁平化、毛玻璃或自定义主题。

| 浅色 | 深色 |
| --- | --- |
| ![浅色设置](docs/assets/beta8-settings.png) | ![深色设置](docs/assets/beta8-settings-dark.png) |

[首页布局](docs/assets/beta8-settings-home.png) · [诊断日志](docs/assets/beta8-settings-logs.png) · [插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)

### v4.2.0-beta.07 测试版更新

- 设置的八个页面共用悬浮侧栏，按「基础设置」「功能扩展」「系统与维护」分组。macOS 26 及以上在导航和操作按钮上使用 Liquid Glass，macOS 14、15 沿用系统毛玻璃材质。开启「减少透明度」后切换到实色背景。
- 修复英文界面里 AI 同步提示和系统登录项状态夹杂中文的问题。诊断页的级别筛选、搜索与复制操作沿用 Beta 6 的规则。
- 源码安装脚本把新备份放到 `backups/installs.noindex/`，减少旧版应用出现在系统搜索中的情况。已有备份原样保留。

![浅色设置窗口](docs/assets/beta7-settings.png)

[深色设置](docs/assets/beta7-settings-dark.png) · [首页布局](docs/assets/beta7-settings-home.png) · [诊断日志](docs/assets/beta7-settings-logs.png) · [插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)

### v4.2.0-beta.06 测试版更新

- 打开 **设置 → 诊断日志**，按信息、警告或错误筛选。可搜索操作名（如 `ai.chat`）、请求编号或 HTTP 状态码（如 `429`）。点「刷新」读取最新记录，「复制筛选结果」只复制当前匹配项。清空会删除全部本机日志，包括轮转备份。
- **详细诊断默认关闭**。开启后记录 AI 对话、联网搜索、插件动作、文件读写、安装脚本、GitHub 请求和钥匙串操作的耗时与结果，按需附 HTTP 状态码、退出码、超时及取消状态。关闭后保留已有记录。
- 日志在写入和显示时过滤常见凭据。详细记录不含聊天正文、剪贴板、命令原文或插件输出。密钥仍存于 Keychain，聊天历史仍是未加密的本机文件。分享前请检查复制内容。
- 设置侧栏新增彩色分类图标，日志直接显示在设置页。保留原有悬浮窗、主题、插件权限及 Beta 5 的 GitHub Release Atom 兜底。

[浅色日志页](docs/assets/preview-settings-logs.png) · [深色日志页（英文）](docs/assets/preview-settings-logs-dark.png)

### v4.2.0-beta.05 测试版更新

- **检查更新失败时弹窗提示**：连接失败、GitHub API 限流或其他错误都会显示原因，可直接“重试”或“打开发布页”，不再只有底部状态和日志。
- **API 限流时仍能确认已是最新版**：GitHub API 不可用时自动改用不消耗 API 配额的 Release Atom 源核对版本；已是最新版会正常提示“当前已经是最新版”。
- 若发布页显示有更新但 API 暂时不可用，会明确提示打开发布页手动下载，不自动下载未经 API 校验的升级包。
- 自检扩展至 52 项，新增 Atom 解析、通道选择与手动下载提示回归；逐项记录见 [CHANGELOG.md](CHANGELOG.md)。

### v4.2.0-beta.04 测试版更新

- **设置**改为八个分类，窗口可缩放；首页布局支持按组拖动六个内置模块、置顶、自定义图标颜色与恢复默认布局。悬浮窗可直接拖动卡片，单击打开，右键置顶；设置列表可拖动手柄、图标或名称。恢复布局不会更改显隐。
- **文本模板**点「插入变量」选择占位符，也可开启动态变量后手动输入（支持日期、时间、剪贴板和命名填空）。例如「{{input:姓名}}，今天是 {{date}}，现在是 {{time}}。」同名只填一次；{{clipboard}} 在确认粘贴时读取剪贴板文本。复制保留原文，动态粘贴在确认时读取剪贴板，填空内容不保存。
- **计算器**在顶部切换标准、科学、换算和历史。试试 sin(π/2)、sqrt(81) 和 2^10；三角函数用弧度。支持长度、质量、温度、时间和存储五类换算，历史保留本次运行最近 50 条。
- **悬浮球**支持滚轮预选模块、点击打开和右键直达；「通用」可开启左右贴边自动隐藏（默认关闭）。
- 新应用图标与石墨青设置/日志配色；悬浮窗默认首页、三套主题和悬浮球图案沿用 Beta 3。
- 已在 Beta 1–3 的用户可通过应用内更新或手动导入升级包；同版本早期本地候选包请用完整 App 覆盖。逐项记录见 [CHANGELOG.md](CHANGELOG.md)。

[开发日志](docs/BETA4.md) · [设置预览](docs/assets/preview-settings.png) · [首页布局](docs/assets/preview-settings-home.png) · [深色设置](docs/assets/preview-settings-dark.png) · [扁平设置](docs/assets/preview-settings-flat.png) · [计算器](docs/assets/preview-module-calculator.png)

### v4.2.0-beta.03 测试版更新

- 按缺陷报告修复 5 项：回滚中途失败不再消耗 JSON 备份、失败时撤销并保留当前插件/JSON/偏好/App、签名前定向清理 FinderInfo/ResourceFork、拒绝 rename 重叠路径、诊断日志跨实例/跨进程并发追加不丢记录；
- 修复切换会话后重试误删其他回答的问题，流式回复缺少结束信号时保留内容并标记中断。
- 设置预览自检使用独立目录。升级时刷新状态不会误触发恢复，回滚会核对版本，插件列表在状态保存后刷新。迁移会拒绝非法偏好值和会覆盖已有数组或标量的路径。
- 自检扩展至 44 项，覆盖回滚失败注入与重试（迁移、重签）、三类签名属性场景、正常/冲突 rename、双实例/双进程各 1500 条与轮转边界；
- 已在 v4.2.0-beta.02 的用户可直接在应用内检查更新；逐项记录见 [CHANGELOG.md](CHANGELOG.md)。

### v4.2.0-beta.02 测试版更新

- 新增**诊断日志**：设置 → 诊断日志可查看、复制最近日志或打开日志目录；记录启动/退出、GitHub 更新检查与下载、升级包校验/安装/回滚、事务恢复、Agent 启动失败等排错事件；
- 日志保存于 `~/Library/Application Support/Toolbox/logs/toolbox.log`，512 KB 自动轮转保留约 1 MB；不记录 AI Key、剪贴板或对话正文；
- 日志窗口支持刷新、复制全部、在 Finder 中显示、确认后清空；中英文界面文案同步；SelfTest 扩展至 37 项；
- 已在 v4.2.0-beta.01 的用户可直接在应用内检查更新下载本版本（Beta 开关默认开启）；逐项记录见 [CHANGELOG.md](CHANGELOG.md)。

### v4.2.0-beta.01 测试版更新

- 引入 Beta 更新通道与版本命名规则 `vx.y.z-beta.xx`（`01`–`99` 两位序号）；支持 Beta 版本比较、升级包、回滚与 Info.plist 写入；
- 设置 → 版本管理新增「接收 Beta 测试版更新」开关（Beta 版本默认开启，正式版默认关闭）；
- GitHub 更新支持识别 Pre-release：开启 Beta 后读取 Release 列表并按 SemVer 选最高版本；正式通道 `/releases/latest` 仍严格拒绝 Beta；
- 构建脚本、升级包生成脚本与 helper 版本校验同步支持 Beta；SelfTest 扩展至 36 项回归检查；发版流程补充 Beta 规则；
- 逐项记录见 [CHANGELOG.md](CHANGELOG.md)。

### v4.1.0 更新亮点

- 正式发布全部审计修复与安全加固：更新事务/回滚、插件与凭据隔离、导出导入 XPC 校验、闹钟通知对账、AI 响应/联网搜索限制与构建安装加固；
- 修复 136 组审计问题中的 134 项（R2-06 ad-hoc 更新签名风险按开源决定保留；C14-02 复核为 n/a），并完成 C25～C29 多轮复核修复；
- 升级包同时包含主 App 与内嵌 helper（含两份 `en.lproj` 语言资源）；SelfTest 扩展至 35 项回归检查；
- 逐项记录见 [CHANGELOG.md](CHANGELOG.md) 与仓库内 [docs/AUDIT-2026-12-26-FIX.md](docs/AUDIT-2026-12-26-FIX.md)。

### 应用内更新（v4.0.5+ · Beta 通道 v4.2.0-beta.01+）

设置 → 版本管理 →「检查 GitHub 更新」默认读取 GitHub 最新正式版 Release，自动下载对应版本的 `Toolbox-<版本>.toolboxupdate.zip`，通过 zip/清单校验后弹出安装确认（安装并重启 / 仅安装 / 取消）。如果当前已经是最新版，会弹出「当前已经是最新版」提示。

- 开启「接收 Beta 测试版更新」后（Beta 版本默认开启），会同时考虑带 Pre-release 标记的 `vx.y.z-beta.xx` 测试版；同核心版本的正式版仍高于 Beta；
- 只接受本仓库 GitHub Release 的 `.toolboxupdate.zip`；下载后仍做 SHA-256 与包结构校验，不会静默安装；
- 需要能访问 `api.github.com` / `github.com`；未登录 GitHub 时受匿名 API 配额限制，失败可手动导入升级包；
- **4.0.4 及更早版本还没有此按钮**，需要先手动导入一次 v4.0.5 升级包；从 v4.0.5 起可直接应用内更新；
- 发版时同时提供完整 App 包（`.app` 的 zip）和升级包；正式版与 Beta 的 tag/Release 规则及本机打包产物清理流程见 [docs/RELEASE.md](docs/RELEASE.md)。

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
| 计算器 | **已实现** | 面板首页 → 计算器 | 四则运算、百分比、科学函数、单位换算、会话历史 |
| 计时器 | **已实现** | 面板首页 → 计时器 | 秒表 + 倒计时，单调时钟计时；面板收起继续、跨重启恢复 |
| 闹钟 | **已实现** | 面板首页 → 闹钟 | 倒计时/定时、每周循环、自定义弹窗、系统通知兜底、稍后 5/10/15 分钟 |
| AI 助手 | **已实现** | 面板首页 → AI 助手 | 流式输出、Markdown、推理等级、联网搜索、停止/重试、最多 100 条对话 |
| 全局搜索 | **部分实现** | 面板内 `⌘F` 或点 🔍 | 模块 / 模板 / 启动项 / 主题 / 设置 / 收起；**不含闹钟、计时器** |
| 模块开关 | **已实现** | 主 App → 首页布局 / 面板「管理」 | 控制模块是否显示在首页 |
| 主题与尺寸 | **已实现** | 主 App → 外观 | 三主题、强调色、边长（正方形单一尺寸）/不透明度/圆角 |
| AI Key 配置 | **已实现** | 悬浮窗 AI → 右上角齿轮 | Key 只存 Keychain；主 App 只读状态，点「在悬浮窗中配置」跳转 |
| 登录项 | **已实现** | 主 App → 数据与启动 | 「开机自动启动」开关（SMAppService） |
| 数据备份 | **已实现** | 主 App → 数据与启动 | 导出/导入 JSON（不含 API Key） |
| 剪贴板历史 | **未实现** | 无 | 规划中 |
| 插件 | **已实现** | 主 App → 插件 / 首页卡片 | 导入 `.toolboxplugin.zip` / `.zip` 插件包；22 种动作、自由布局、脚本/流程、自定义首页模块、原生 Swift 插件（dylib）、9 类权限、完全信任 |
| 版本管理与升级 | **已实现** | 主 App → 版本管理 / 导入升级包 | `.toolboxupdate.zip`；核心/插件/资源升级、声明式迁移、同 major 单步回滚、v5 大更新不可回滚；v4.0.5 起从 GitHub 检查/下载升级包；v4.2.0-beta.01 起支持 Beta 通道与开关 |
| 诊断日志 | **已实现** | 主 App → 诊断日志 | 本机文件日志 `~/Library/Application Support/Toolbox/logs/toolbox.log`（512 KB 轮转，约 1 MB）；记录启动/更新/回滚/Agent 启动等排错事件；支持可选详细诊断、筛选、搜索、复制匹配项、Finder 显示与清空；不记录 AI Key、剪贴板或对话 |
| 界面语言 | **已实现** | 主 App → 通用 → 语言 | 跟随系统 / 简体中文 / English；重启后生效；更新记录与代码注释不翻译 |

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

共 22 种动作，完整列表见 [docs/PLUGIN-SPEC.md](docs/PLUGIN-SPEC.md)（这是能力表，不代表插件能复刻内置模块）。变量 `{{字段}}`、`{{date}}`、`{{clipboard}}`、`{{output}}` 等会展开。网络、剪贴板、文件、应用、通知、朗读、快捷指令、Shell 都需要在 `permissions` 里声明；`open_url` 只允许 http/https/mailto，`shell` 执行前二次确认，`read_file` 由用户选文件，`write_file` 只能写插件自己的 output 目录。新插件导入后默认停用；覆盖已有插件时，只有原本已启用且本次没有任何新增权限才会保留启用；`secret` 字段只存 Keychain（按页面作用域隔离）。默认是标准安全模式；`network` 只允许公网 http(s)，`read_file` 需用户选文件、`write_file` 限插件 `output/`、`shell` 每次确认。导入时勾选「完全信任」或在设置页给单个插件授权后，才会放开任意文件路径、本机/内网 HTTP 与 Shell 确认；信任会在重新导入时清除；导出插件包默认排除 `values.json` / `values-*.json` / `output/` 等本机数据。

## 权限与隐私

- **辅助功能**：仅用于合成 `⌘V` 实现自动粘贴；没有权限时降级为「仅复制」，不会静默失败；
- **剪贴板**：粘贴前快照原剪贴板，自动粘贴成功后约 1.5 秒恢复；仅复制/事件失败时保留文本供手动粘贴；
- **AI Key**：只存 Keychain（Data Protection），不写 JSON、不写诊断日志、不经进程间通知传输；
- **AI 请求**：只在用户点击发送时发生；开启「联网搜索」会先调用 DeepSeek Search（按次计费，约 ¥5/1000 次，自 2026-11-01 起收费）；
- **无遥测、无账号**：不收集使用数据。

---

## 已知限制

- **未公证**：ad-hoc 签名、未走 Apple 公证，首次打开可能被 Gatekeeper 拦截（右键 →「打开」）；发布包目前只提供 arm64；
- **辅助功能授权**：首次安装需在「系统设置 → 隐私与安全性 → 辅助功能」中开启 `ToolboxAgent.app`，不是 `Toolbox.app`；v4.0.4 起使用固定 identifier designated requirement，之后更新 helper 不再因 cdhash 变化失效；如曾授权失效，请使用 设置 → 通用 → 辅助功能 →「修复授权…」；
- **内置模块固定为六项**；插件可以添加声明式模块或原生 Swift 插件（完全信任后加载 dylib），但不能替换悬浮窗窗框/设置页本身；
- **全局搜索不含闹钟/计时器**；

---

## 路线图与验证

| 版本 | 内容 | 状态 |
|---|---|---|
| v4.0.0 | 版本管理 / 升级包与回滚、原生 Swift 插件 SDK、插件安全审查修复 | 已发布 |
| v4.0.1 | 精简版本管理文案与弹窗，合并安装/回滚与重启操作 | 已发布 |
| v4.0.2 | 解决 ad-hoc 更新后辅助功能授权失效；授权修复入口；macOS 27 设置链接 | 已发布 |
| v4.0.3 | 修复 4.0.2 首次升级 helper 签名引导问题；清理旧 TCC 条目 | 已发布 |
| v4.0.4 | AI 气泡操作行不遮挡正文；ad-hoc 固定 identifier 签名规则，后续更新不再失效 | 已发布 |
| v4.0.5 | 应用内检查 GitHub 更新并下载 `.toolboxupdate.zip`；更新发版/清理工作流 | 已发布 |
| v4.0.6 | 「当前已经是最新版」提示文案；latest Release 缓存绕过 | 已发布 |
| v4.0.7 | 界面中英双语（设置 → 通用 → 语言）；英文 GitHub 介绍页 README.en.md | 已发布 |
| v4.0.8 | 修复应用内升级后主设置页英文、悬浮面板仍中文；升级包补齐 helper 的 en.lproj | 已发布 |
| v4.0.9 | 加快悬浮球展开/收起动画（展开 0.42s → 0.24s） | 已发布 |
| v4.1.0 | 正式版：审计修复与安全加固（更新事务/回滚、插件隔离、闹钟/AI/导出、构建安装与 35 项自检） | 已发布 |
| v4.2.0-beta.01 | 首个 Beta：Beta 更新通道、`vx.y.z-beta.xx` 版本规则、设置页 Beta 开关与 36 项自检 | Pre-release（历史） |
| v4.2.0-beta.02 | 诊断日志功能、日志查看窗口与设置页入口；37 项自检 | Pre-release（历史） |
| v4.2.0-beta.03 | 修复 Beta 2 报告 5 项和候选版复查 9 项，44 项自检 | Pre-release（历史） |
| v4.2.0-beta.04 | 新设置与图标；首页布局、模板动态变量、计算器科学/换算/历史、悬浮球增强；51 项自检 | Pre-release（历史） |
| v4.2.0-beta.05 | 检查更新失败弹窗提示；API 限流时用 Release Atom 兜底确认最新版；52 项自检 | Pre-release（历史） |
| v4.2.0-beta.06 | 详细诊断、隐私过滤、设置侧栏与内嵌日志页；55 项自检 | Pre-release（历史） |
| v4.2.0-beta.07 | Liquid Glass 设置窗口、英文状态提示修复与安装备份目录调整 | Pre-release（历史） |
| v4.2.0-beta.08 | 恢复 macOS 系统设置样式，适配浅色、深色和小窗口 | Pre-release（历史） |
| v4.2.0-beta.09 | 英文设置提示、后台诊断、隐私过滤和插件 HTTP 超时修复 | Pre-release（历史） |
| v4.2.0-beta.10 | 悬浮窗英文提示、插件与更新错误本地化、密钥脱敏 | Pre-release（历史） |
| v4.2.0 | 正式版：新设置与图标、首页布局、模板变量、计算器、悬浮球、详细诊断与完整英文提示；60 项自检 | **当前正式版·已发布** |
| v4.x | 后续小更新（同 major，可回滚） | 规划中 |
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

自检当前覆盖：面板尺寸/主题、AI 会话隔离、旧数据迁移、闹钟过去时间、面板高度范围、粘贴结果文案、baseURL 校验、存储 schemaVersion 迁移、诊断日志格式/轮转/权限/隐私/并发/筛选复制等。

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
| ![calc](docs/assets/preview-module-calculator.png) | ![ai](docs/assets/preview-module-ai.png) | ![settings](docs/assets/beta8-settings.png) |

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
├── CHANGELOG.md              # 版本变更记录
├── LICENSE                   # MIT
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
    ├── assets/               # README 预览图
    ├── plugins/              # 插件示例 zip
    ├── plugin-sdk/           # 原生插件 SDK
    └── *.md                  # 插件协议 / 开发手册 / 升级包规范
```

### 双 App 通信

- 共享配置：`UserDefaults(suiteName: "local.toolbox.state")`
- 事件：`DistributedNotificationCenter`（显示/隐藏面板、主题变更、模块开关、Key 状态变更等）
- **密钥不经 IPC**：Key 只由 Agent 写入 Keychain，跨进程只通知「已变更」不携带密钥
- 数据文件：`~/Library/Application Support/Toolbox/modules/<module>/`，统一 `{"schemaVersion":1,"data":[...]}` 信封

---

## 反馈与贡献

- 发现问题：到 [Issues](https://github.com/sxbdgrjm/toolbox/issues) 提交，尽量附上 macOS 版本、Toolbox 版本和复现步骤；
- 想改代码：先看 [开发手册](docs/DEVELOPER-HANDBOOK.md)，fork 后提 Pull Request；
- 插件作者：直接读 [插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)，示例在 [docs/plugins](docs/plugins)。

## 开源协议与声明

本项目使用 [MIT License](LICENSE)。可以自由使用、修改、分发和商用，请保留版权声明与许可声明。

- [AI-DISCLOSURE.md](AI-DISCLOSURE.md)：AI 生成声明
- [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)：第三方代码、工具依赖与素材说明

---

## 文档索引

### 给工具箱源代码开发者

| 文档 | 内容 | 时效 |
|---|---|---|
| [docs/DEVELOPER-HANDBOOK.md](docs/DEVELOPER-HANDBOOK.md) | **开发手册**：架构、数据、构建、内置模块、调试、发布 | 改代码必读 |

### 给做插件的人

| 文档 | 内容 | 时效 |
|---|---|---|
| [docs/PLUGIN-AUTHORING-GUIDE.md](docs/PLUGIN-AUTHORING-GUIDE.md) | **插件开发手册**：zip 包、main.swift、动作/模块/宿主修改、分享 | 写插件先看 |
| [docs/PLUGIN-AUTHORING-GUIDE.docx](docs/PLUGIN-AUTHORING-GUIDE.docx) | **插件开发手册 Word 版**（排版好，可直接转发） | 发给插件开发者 |
| [docs/PLUGIN-SPEC.md](docs/PLUGIN-SPEC.md) | **插件协议 v1**：完整字段、动作、权限、版本策略 | 协议参考 |
| [docs/UPGRADE-PACKAGE.md](docs/UPGRADE-PACKAGE.md) | **升级包规范**：包结构、SHA-256、迁移、回滚规则 | 发布更新前看 |
| [docs/RELEASE.md](docs/RELEASE.md) | **发版工作流**：GitHub Release 资产、应用内更新、打包清理 | 发版必读 |
| [README.en.md](README.en.md) | English overview (GitHub landing page) | English intro |
| [CHANGELOG.md](CHANGELOG.md) | 版本变更记录 | 版本发布 |
| [docs/plugin-sdk/](docs/plugin-sdk/) | 原生插件 SDK 与编译说明 | 做原生插件 |
| [docs/plugins/](docs/plugins/) | 可导入的 zip 插件包示例 | 快速试导入 |
