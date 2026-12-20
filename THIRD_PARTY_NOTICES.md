# 第三方代码与素材声明 / Third-Party Notices

最后核对：2026-12-20。

## 1. 应用运行时

Toolbox 的 Swift 代码**没有内置、复制或链接第三方源代码库**。仅使用 macOS 系统框架，例如：

- SwiftUI / AppKit / Foundation / Combine
- Carbon、ApplicationServices、CoreGraphics、CoreVideo
- AVFoundation、ImageIO、QuartzCore
- Security、CryptoKit、ServiceManagement、UserNotifications、UniformTypeIdentifiers

系统字体（PingFang SC、Helvetica Neue、Menlo）与 SF Symbols 由 macOS 提供，不随仓库分发；其使用受 Apple 的许可条款约束。本项目与 Apple 无关联。

## 2. 开发与构建工具（不随 App 分发）

以下工具只用于生成文档/宣传片/安装包，不包含在 `Toolbox.app` 中：

| 工具 | 用途 | 许可 |
|---|---|---|
| [python-docx](https://github.com/python-openxml/python-docx) | 生成 `docs/PLUGIN-AUTHORING-GUIDE.docx` | MIT |
| [Pillow](https://python-pillow.org/) | `tools/promo/render_promo.py` 逐帧合成 | MIT-CMU / HPND |
| [NumPy](https://numpy.org/) | 宣传片音效与图像处理 | BSD-3-Clause |
| Xcode / Swift 工具链、macOS `codesign`、`ditto`、`osascript` | 编译、签名、打包、Keynote 自动化 | Apple 工具许可 |
| [XcodeGen](https://github.com/yonaskolb/XcodeGen)（可选） | 由 `project.yml` 生成 Xcode 工程 | MIT |

这些工具各自的版权归其作者所有，使用须遵守其许可；本仓库没有复制它们的源码。

## 3. 内容与素材

- `Resources/AppIcon.icns`、`docs/assets/` 下的预览图由本项目自身（含 AI 辅助）生成；
- `docs/plugins/` 下的示例插件与脚本由本项目编写；
- `tools/promo/` 的音效由 `make_sfx.py` 程序合成，无第三方音乐/录音；
- `README.md` 中的 shields.io 徽章是外部图片服务，不随仓库分发。

## 4. 外部服务与商标

AI 设置中的 DeepSeek、OpenAI、Ollama 等只是可配置的服务地址示例；用户请求会直接发往用户选择的第三方服务，受其服务条款与隐私政策约束。本项目与这些厂商无关联，也不代表其背书。

Raycast、Alfred、Apple、GitHub 等名称仅用于说明兼容性或作对比，商标归各自权利人所有。

## 5. 来源核对方式

- 代码注释/文档中如有第三方引用，应同时写明来源与许可；目前全仓搜索未发现此类引用或 vendored 源码；
- 如发现遗漏，请提交 Issue，我们会在本文件和对应文件中补充署名、来源链接与许可。

> 详细的 AI 生成说明见 [AI-DISCLOSURE.md](AI-DISCLOSURE.md)。
