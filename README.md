<div align="center">

[简体中文](README.md) · [English](README.en.md)

# 工具箱 Toolbox

**按 `⌘⇧Space`，随时唤出常用工具。**

[![Release](https://img.shields.io/github/v/release/sxbdgrjm/toolbox?display_name=tag&label=release)](https://github.com/sxbdgrjm/toolbox/releases/latest)
[![License](https://img.shields.io/badge/license-MIT-2ea44f.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%2014%2B%20arm64-000000.svg)](#下载与安装)
[![Downloads](https://img.shields.io/github/downloads/sxbdgrjm/toolbox/total)](https://github.com/sxbdgrjm/toolbox/releases)

[下载 v4.2.0 正式版](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0) · [快速上手](#快速上手) · [插件](#插件) · [从源码构建](#从源码构建)

<img src="docs/assets/preview-flat.png" width="440" alt="工具箱悬浮面板的六个内置模块">

</div>

工具箱是一款适用于 Apple Silicon Mac 的悬浮工具面板。写邮件时，可以直接把常用回复粘贴到光标处。处理文件时，可以从同一面板打开文件夹、换算单位或设置提醒。关闭设置窗口后，悬浮窗和闹钟仍由后台的 ToolboxAgent 运行。

## 下载与安装

**系统要求**　Apple Silicon（arm64），macOS 14 或更高版本。当前正式版为 **v4.2.0**，发布于 2027 年 1 月 2 日。

| 你的情况 | 操作 |
|---|---|
| 首次安装，或使用早于 v4.1.0 的版本 | 下载[完整应用包](https://github.com/sxbdgrjm/toolbox/releases/download/v4.2.0/Toolbox-4.2.0-macOS-arm64.zip)，解压后把 `Toolbox.app` 拖入「应用程序」。替换旧版前先退出工具箱。 |
| 正在使用 v4.1.0 或任一 v4.2.0 Beta | 打开「设置 → 版本管理 → 检查 GitHub 更新」。也可以下载[升级包](https://github.com/sxbdgrjm/toolbox/releases/download/v4.2.0/Toolbox-4.2.0.toolboxupdate.zip)，保留 ZIP 原文件，在「版本管理」中选择「导入升级包…」。 |
| 想核对下载文件 | 下载 [SHA256SUMS.txt](https://github.com/sxbdgrjm/toolbox/releases/download/v4.2.0/SHA256SUMS.txt)，将所下载 ZIP 的 SHA-256 与同名条目比对。 |

发布包使用 ad-hoc 签名，未经 Apple 公证。首次打开时 macOS 可能提示无法验证开发者。请先确认文件来自[本仓库的发布页](https://github.com/sxbdgrjm/toolbox/releases/latest)，并核对校验值。升级前可在「设置 → 数据与启动」导出重要数据。

## 快速上手

1. 打开 `Toolbox.app`，按 `⌘⇧Space` 显示或隐藏面板。也可以从菜单栏打开工具箱。
2. 打开「文本模板」，新建一条常用回复。回到需要输入的应用，定位光标，再唤出面板并点「粘贴」。
3. 如需自动粘贴，在「系统设置 → 隐私与安全性 → 辅助功能」中允许 **ToolboxAgent**。未授权时，工具箱会把文本复制到剪贴板，可用 `⌘V` 手动粘贴。授权失效时，可在「工具箱设置 → 通用」中使用「修复授权…」。
4. 在面板中按 `⌘F` 查找模块、模板、快捷方式、插件或命令。用方向键选择，按回车执行。搜索支持中英文模块名，暂不检索具体闹钟和计时器记录。

### 六个内置模块

| 模块 | 用法 |
|---|---|
| 文本模板 | 按组保存常用文本。启用动态变量后，可插入 `{{date}}`、`{{time}}`、`{{input:姓名}}` 和 `{{clipboard}}`。粘贴时填写变量，读取剪贴板前需要确认。「复制」保留模板原文。 |
| 快速启动 | 将网页、文件和文件夹保存为快捷方式，分组后从面板打开。 |
| 计算器 | 计算百分比、使用科学函数、换算单位，查看最近 50 条计算记录。 |
| 计时器 | 用秒表计圈或设置倒计时，收起面板后继续计时。 |
| 闹钟 | 设置一次性或每周重复提醒，自定义提示音和弹窗。到点后可推迟 5、10 或 15 分钟。 |
| AI 助手 | 配置服务地址、模型和 API Key，查看流式回复，复制 Markdown 代码块。使用 DeepSeek 官方接口时可选联网搜索。 |

### 调整面板

- 拖动标题区或悬浮球移动位置。拖动右边、底边或右下角可调整正方形面板的大小，边长为 360–640 点，默认 428 点。
- 收起为悬浮球后，用滚轮选择模块，点击打开，或右键选择。可开启左右贴边自动隐藏。
- 在「设置 → 首页布局」中排列、置顶或隐藏模块，调整图标颜色。在「外观」中选择扁平化、毛玻璃或自定义主题。
- 设置窗口跟随系统浅色和深色外观。在「通用」中可选择跟随系统、简体中文或 English，重启后应用语言设置。

## 数据、联网与诊断

**本机数据。** 工具箱无需注册账号。模板、快捷方式、闹钟、计时器状态和 AI 对话记录保存在本机。应用没有为聊天记录额外加密。「数据与启动」导出的 JSON 包含模板、快捷方式、闹钟和 AI 对话，不包含 API Key。导入会替换这四类数据，请妥善保管备份。

**AI 与联网搜索。** 在「设置 → AI 助手」填写服务地址和模型，点「在悬浮窗中配置」管理 API Key。密钥保存在 macOS 钥匙串中。发送或重试消息时，工具箱会把请求和相关对话上下文发送给所选服务。开启联网搜索后，还会先向 DeepSeek Search 发送查询。「测试连接」会请求 `/models`，不发送聊天正文。服务商可能按用量收费。

**诊断日志。** 在「设置 → 诊断日志」中按级别筛选，或搜索操作名、请求编号和 HTTP 状态码。详细诊断默认关闭。排错时先开启，复现问题后刷新，点「复制筛选结果」，再关闭详细诊断。日志记录耗时和结果，隐藏无法解析的行，过滤凭据，不记录对话正文或剪贴板内容。日志在本机按 512 KB 轮转，保留一份旧文件。分享前请再次检查内容。

## 插件

从[示例插件](docs/plugins/)中下载一个 ZIP，例如[问候生成器](docs/plugins/com.example.hello.toolboxplugin.zip)，在「设置 → 插件 → 导入插件 / 升级包…」中打开。核对权限、访问域名和脚本后再导入。新插件默认停用，需在列表中手动开启。

插件可以增加面板卡片、输入表单和操作，也可以按声明的权限访问文件或联网。标准模式下，Shell 命令需要逐次确认。**完全信任**会放宽文件和网络限制，允许免确认执行 Shell 命令、运行包内脚本及加载原生代码。原生插件与悬浮窗在同一进程运行，崩溃可能导致悬浮窗退出。只对已核查来源和代码的插件授予完全信任。

开发插件可从[插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)或 [Word 版](docs/PLUGIN-AUTHORING-GUIDE.docx)开始，再查阅[协议字段](docs/PLUGIN-SPEC.md)和[原生插件 SDK](docs/plugin-sdk/)。

## 更新与回滚

- 默认情况下，正式版只检查 GitHub 上的正式版更新。需要测试新版时，在「版本管理」打开「接收 Beta 测试版更新」。已有选择会保留。同一版本的正式版优先于所有 Beta，因此 v4.2.0 用户无需安装历史 Beta。
- 发现新版本后，工具箱会下载升级包，校验包结构和文件哈希，再由你确认安装。GitHub API 限流时会尝试读取发布订阅源。如无法自动下载，可从发布页手动导入升级包。
- 同一主版本内通过升级包更新后，可在「版本管理」回滚一次。只保留最近一个回滚点，跨主版本更新会清除它。直接替换应用不会创建应用内回滚点。

[查看 v4.2.0 发布说明](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0) · [查看完整变更记录和历次 Beta](CHANGELOG.md)

## 从源码构建

使用带 macOS SDK 的 Swift 工具链，在仓库根目录依次运行以下命令。

```bash
./build-app.sh
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test
```

运行 `./run-app.sh` 启动构建产物。如需安装到「应用程序」，运行 `./install-apps.sh`，脚本会先备份已有应用。设置主程序位于 `Apps/ToolboxMain`，悬浮窗位于 `Apps/ToolboxAgent`，两者共用 `Apps/Shared` 中的代码。

[开发手册](docs/DEVELOPER-HANDBOOK.md) · [升级包规范](docs/UPGRADE-PACKAGE.md) · [发布流程](docs/RELEASE.md)

## 反馈与声明

请在 [Issues](https://github.com/sxbdgrjm/toolbox/issues) 中提供 macOS 版本、工具箱版本和复现步骤。欢迎提交 Pull Request。

项目采用 [MIT 许可证](LICENSE)。本项目的代码和文档主要由 DeepSeek 和 GPT 根据作者的要求生成和修改。作者负责审阅、测试与发布。详见 [AI 生成声明](AI-DISCLOSURE.md)和[第三方组件与素材说明](THIRD_PARTY_NOTICES.md)。

## 界面预览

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

| 计时器 | 深色毛玻璃 | 悬浮球 |
|---|---|---|
| ![timer](docs/assets/preview-timer-frosted.png) | ![dark](docs/assets/preview-frosted-dark.png) | ![ball](docs/assets/preview-ball.png) |
