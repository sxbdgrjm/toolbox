# 工具箱开发手册

> **这份文档给“工具箱源代码开发者”（贡献者）看**：改 Swift 代码、加内置模块、调数据与构建、发版本。
>
> 只想做插件、不改源代码？请看 [插件开发手册](PLUGIN-AUTHORING-GUIDE.md)。
>
> 目标：30 分钟内跑起来，并按统一规范扩展。
> 相关文档：[插件协议](PLUGIN-SPEC.md) · [插件开发手册](PLUGIN-AUTHORING-GUIDE.md) · [变更记录](../CHANGELOG.md) · [README](../README.md)

---

## 1. 项目结构

```
toolbox/
├── Apps/
│   ├── Shared/                      # 两个 target 共享
│   │   ├── Theme.swift              # ThemeKind / ThemeTokens / PanelMetrics
│   │   ├── DesignSystem.swift       # IconTile / PillButton / cardSurface
│   │   ├── SharedKeys.swift         # UserDefaults suite + 通知名
│   │   ├── ModuleCatalog.swift      # 内置六模块目录
│   │   ├── UpdatePackage.swift      # 升级包格式、SemVer、安全解压与校验
│   │   ├── UpdateManager.swift      # 升级应用、快照、回滚、声明式迁移
│   │   ├── Permissions.swift        # AX 权限/系统设置链接/TCC 重置
│   │   ├── PluginManifest.swift     # 插件协议 v1 + 校验
│   │   ├── PluginStore.swift        # 插件安装/启停/信任/导出/加载
│   │   ├── PluginPackage.swift      # zip 安全解压与导出
│   │   ├── PluginScript.swift       # 插件文本处理指令（script 动作）
│   │   ├── PluginShellRunner.swift  # 插件/脚本/安装钩子的 shell runner
│   │   ├── PluginNetworkPolicy.swift# 插件 HTTP 边界（IP/DNS）
│   │   ├── NativePluginSDK.swift    # 原生插件协议（ToolboxNativePlugin）
│   │   ├── AIConfig.swift           # AI 配置 + 地址归一化
│   │   ├── StoreFile.swift          # schemaVersion 信封 + 损坏备份
│   │   ├── AppRestart.swift         # 结束设置 App + Agent 并重开
│   │   ├── AppLog.swift             # 诊断日志（轮转文件日志 + 读取/清空）
│   │   └── Permissions.swift / Keychain.swift / HostPaths.swift
│   ├── ToolboxAgent/                # LSUIElement 常驻 + 悬浮面板
│   │   └── Sources/
│   │       ├── PanelController.swift  # 窗口、拖动、缩放、粘贴、通知
│   │       ├── PanelView.swift        # 首页网格 / 模块页 / 管理态
│   │       ├── Models.swift           # PanelModel / PanelActions / ModuleKind
│   │       ├── PluginRunnerView.swift # 插件运行器（布局/字段/动作）
│   │       ├── NativePluginHost.swift # 原生 dylib 加载/上下文/容器
│   │       ├── ModulesViews.swift / UnitConverter.swift  # 计算器与换算
│   │       ├── SearchView.swift       # 全局搜索（含插件模块）
│   │       ├── AIChatView.swift / AIService.swift / MarkdownView.swift
│   │       ├── Alarm* / Timer* / Paste* / Launcher*
│   │       └── SelfTest.swift         # 无 GUI 自检 + 升级/原生/插件回归
│   └── ToolboxMain/                  # 设置窗口
│       └── Sources/
│           ├── ToolboxMainApp.swift   # 设置界面、插件导入
│           ├── UpdateController.swift # 升级包导入/回滚/合并弹窗
│           ├── LogViewerSheet.swift   # 内嵌诊断日志页
│           ├── MainPreview.swift / SettingsDesign.swift / PanelLauncher.swift
├── docs/
│   ├── PLUGIN-SPEC.md               # 插件协议
│   ├── PLUGIN-AUTHORING-GUIDE.md    # 插件开发手册（Word 由脚本生成）
│   ├── UPGRADE-PACKAGE.md           # 升级包规范
│   ├── plugin-sdk/                  # 原生插件 SDK 与编译说明
│   ├── DEVELOPER-HANDBOOK.md        # 本文
│   ├── assets/                      # README 预览图
├── tools/
│   ├── make_update_package.py       # 生成 .toolboxupdate.zip
│   ├── build_plugin_guide_docx.py   # Markdown → Word
│   └── promo/
├── VERSION                          # 单一版本源（build-app 写入 Info.plist）
├── CHANGELOG.md
├── README.md / CHANGELOG.md
├── build-app.sh / run-app.sh
├── build-agent.sh / build-main.sh / install-apps.sh
├── project.yml                      # IDE 参考；发布以 build-app.sh 为准
└── build -> ~/Library/Caches/ToolboxBuild
```

## 2. 进程与生命周期

| 进程 | 形态 | 职责 |
|---|---|---|
| `Toolbox.app` | 单一可见 App；设置窗口 + 内嵌 `Contents/Library/Helper/ToolboxAgent.app` | 设置、插件管理、导入导出 |
| `ToolboxAgent`（helper） | `LSUIElement`、菜单栏 ▦、`NSPanel(.nonactivatingPanel)` | 悬浮面板、六个模块、插件运行、闹钟弹窗、计时器 |

- 关闭主 App 不影响 Agent；`⌘⇧Space` 切显示/隐藏。
- 两个进程通过 `UserDefaults(suiteName: "local.toolbox.state")` 共享配置，通过 `DistributedNotificationCenter` 发事件（主题、模块、插件、AI 配置、显隐）。
- **密钥不经 IPC**：Key 只由 Agent 写入 Keychain；主 App 只读状态。

## 3. 数据与存储

| 数据 | 位置 | 格式 |
|---|---|---|
| 配置 | `UserDefaults(local.toolbox.state)` | 标量、布尔、模块顺序数组与颜色字典 |
| 模板 / 启动项 / 闹钟 / AI 对话 | `~/Library/Application Support/Toolbox/modules/<module>/*.json` | `{"schemaVersion":1,"data":[...]}` |
| 插件 | `~/Library/Application Support/Toolbox/plugins/<id>/` | `plugin.json` + `values.json` + `values-<module-id>.json` + `output/` |
| 插件 secret | Keychain（account：`plugin.<id>.<scope>.<field>`，scope = `main` / `module.<page>`） | 字符串；`values*.json` 不落盘 |
| 完全信任 | defaults `plugin.<id>.trusted` | 布尔；用户本地授权，重新导入/卸载清除 |
| API Key | Keychain（`local.toolbox.ai` / `apiKey`） | 字符串 |
| 备份 | `~/Library/Application Support/Toolbox/backups/installs.noindex/` | Beta 7 起由安装脚本保存的旧 App，早期备份仍在上级目录 |
| 诊断日志 | `~/Library/Application Support/Toolbox/logs/toolbox.log`（旧文件 `toolbox.log.1`） | 纯文本行日志；目录 0700 / 文件 0600；512 KB 轮转，约保留 1 MB；不记录 AI Key、剪贴板、对话正文或插件数据值 |

- `StoreFile` 统一信封：旧裸 JSON 自动升级；解码失败先备份 `.corrupt-<时间戳>.json`。
- 新增字段必须 `decodeIfPresent` 并提供默认值，保持向后兼容。

## 4. 构建 / 运行 / 验证

```bash
cd /path/to/toolbox

./build-app.sh && ./run-app.sh        # 单一 Toolbox.app（设置 + 内嵌 Agent）
./build-app.sh && ./install-apps.sh   # 安装到 /Applications

# 无 GUI 自检（预览图写入 .build/previews/）
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test
```

- 构建产物经 `build` 软链到 `~/Library/Caches/ToolboxBuild`，避开 Desktop 的 Finder 元数据破坏签名。
- Xcode 工程：`project.yml` 仍保留双 target 供 IDE 开发；**发布/安装以 `build-app.sh` 组装的单一 Toolbox.app 为准**。
- `--self-test` 覆盖：面板尺寸/正方形、主题、AI 会话隔离、旧数据迁移、闹钟过去时间、粘贴结果、baseURL、插件协议、布局/脚本、网络策略、流程/升级、示例插件、原生插件加载、升级包/回滚/trust/签名、Shell 执行器、首页布局、动态模板、贴边与滚轮、计算器百分比与科学函数、换算、历史、导出不含 Key、诊断日志格式/轮转/权限等。
- 自检进程会设 `TOOLBOX_DISABLE_KEYCHAIN=1`，避免 ad-hoc 重签后 Keychain ACL 弹窗卡住无 GUI 进程；正常 App 仍走 Keychain。

## 5. 新增一个内置模块

内置模块是 SwiftUI 视图，适合“需要深度系统能力”的功能；普通功能优先做成插件。

1. `Apps/Shared/ModuleCatalog.swift`：加 `ModuleKind` case，补 `title / homeSubtitle / symbol / tint / moduleID`；
2. `PanelView.detail(_:)`：加对应视图分支；
3. `badge(for:)`：可选，补卡片底部活数据；
4. 数据持久化：用 `StoreFile` 信封 + 独立目录，参考 `PasteStore`；
5. 设置页：模块列表从 `ModuleKind.allCases` 自动生成，无需手写；
6. 加到 `SelfTest` 预览（`ModuleKind.allCases` 循环会自动渲染）；
7. 跑 build + self-test，更新 README 能力表与 CHANGELOG。

## 6. 插件系统（改协议 / 执行器必读）

插件是 JSON，不需要重新编译；完整字段见 [PLUGIN-SPEC.md](PLUGIN-SPEC.md)。改协议时同时更新：
`PluginManifest`、`PluginRunnerView` / `PluginShellRunner`、协议文档、作者指南（含 Word）、`SelfTest`。

### 6.1 当前能力（schemaVersion = 1）

- **8 类权限**：`network / clipboard / files / shell / apps / notifications / speech / shortcuts`；
- **22 种动作**：open_url / open_path / open_app / copy / paste / read_clipboard / show_text / http / shell / read_file / write_file / choose_file / save_file / notify / speak / transform / script / sequence / branch / open_settings / run_shortcut / run_script；
- **自定义首页模块**：`modules` 数组，每个模块有独立 fields / actions / layout，首页多出卡片；
- **9 种字段**：text / textarea / number / secret / select / toggle / date / slider / color；
- 可选顶层 `layout` 布局树；`script` 内置 15 个文本 op；`sequence` / `branch` 支持流程；
- 模板变量：字段、`{{output}}`、`{{date}}`、`{{clipboard}}`、`{{home}}` 等（与文本模板模块无关）。

### 6.2 执行模型

```
PanelView 点击插件卡片
  → PanelModel.activePluginID
  → PluginRunnerView(manifest, pluginDirectory)
  → 用户填字段 → 点动作 → activeActionID 防双击
  → run(async -> Bool) 权限检查 → 渲染模板 → 执行动作
  → sequence/branch 逐步 await，失败即停并保留首个错误
```

关键约束：

- **HTTP**：`PluginNetworkPolicy` 先查字面 IP / 映射域名，再做 DNS 预解析；禁重定向；响应上限 5MB；
- **Shell**：`PluginShellRunner` 用 `posix_spawn + POSIX_SPAWN_SETPGROUP`，30s 对组 SIGTERM、35s SIGKILL，1MB 截断，cwd 固定插件 `output/`；
- 本机 HTTP：Toolbox.app 与内嵌 helper 的 Info.plist 已加 `NSAllowsLocalNetworking`，信任模式可访问 `localhost` / `.local`；
- **文件**：`read_file` 弹用户选择器 + 5MB；`write_file` 只允许 `output/` 相对路径，并解析 symlink 防越界；
- **secret**：Keychain `plugin.<id>.<scope>.<field>`（主页面 / 模块页面隔离，兼容迁移旧键）；defaults 存存在标记；清空输入会删除 Keychain 旧值并回读确认；
- **完全信任**：`PluginStore.isTrusted/setTrusted`，只由用户在导入勾选或设置页按钮授予；Runner 用它放开文件任意路径、本机/内网 HTTP、重定向、Shell 确认和任意 URL scheme，标准模式边界不变；
- **校验**：`validate()` 严格（layout 必须覆盖字段、动作 id 全树唯一、数量/深度/权限）；导入与加载同一套规则，不兼容旧格式；
- **导入**：确认页列权限/动作/域名/快捷指令；新插件默认停用；覆盖已有插件仅当原本启用且本次没有任何新增权限才保留启用；2MB 上限；备份保留 3 份；
- **加载**：目录名必须等于 `manifest.id`，否则进 `loadFailures`；设置页可直接删除失败目录。

### 6.2.1 自定义模块

- `PluginModule`（manifest 的 `modules`）复用主页面校验：模块 id 唯一、字段/动作/布局合法；模块使用 manifest 权限与信任状态；
- 首页 `PanelView` 生成模块卡片，点击后 `PanelModel.activePluginPageID` 指定页面，`PluginRunnerView(pageID:)` 渲染模块字段/动作/布局；
- 模块字段值写 `values-<module-id>.json`，不和主页面共用。

### 6.2.2 原生插件（native）

- manifest `native` 指向包内 dylib、`@objc` 入口类与模块元数据；
- 只有完全信任后 `NativePluginHost` 才 `dlopen`，通过 Objective-C selector 调 `makeViewControllerWithModuleID:context:`，把返回的 `NSViewController` 放进面板；
- 上下文由 `NativePluginContext` 提供主题、目录、状态栏、剪贴板、面板高度等服务；
- 原生代码与宿主同进程，无崩溃隔离；只支持 arm64，且 dylib 作为可执行代码必须信任。

### 6.2.3 zip 插件包与脚本

- zip 包由 `PluginPackage.prepare` 安全解压（拒绝 `..`/绝对路径/符号链接，≤50MB、解压 ≤100MB、≤2000 文件），`PluginStore.installPreparedPackage` 保留旧 `values.json`、全部 `values-<module-id>.json` / `output/`；
- 包内任意资源解压到插件目录，模板变量 `{{plugin_dir}}` / `{{plugin_output}}` 可访问；
- `run_script` 动作在完全信任下运行包内 `sh/bash/zsh/python3/node/swift/ruby/osascript` 脚本，环境变量 `TOOLBOX_PLUGIN_DIR` / `TOOLBOX_PLUGIN_OUTPUT` / `TOOLBOX_APP_BUNDLE`；
- `postInstall` 只在 zip 导入且勾选完全信任时由主 App 执行，可修改宿主；修改 App bundle 会破坏 ad-hoc 签名，需重新签名。

### 6.3 新增动作 / 字段 / 校验的步骤

1. `PluginManifest`：加 `Kind`、`requiredPermission`、`validate` 必填字段；
2. `PluginRunnerView.run`：加执行分支，并在 `defaultSymbol` 补图标；
3. 网络/文件/Shell 动作必须复用 `PluginNetworkPolicy` / 文件边界 / `PluginShellRunner`，不要新开裸通道；
4. 新增模板变量需同步 `PluginTemplate`，并检查与保留字段 id 的冲突；
5. `SelfTest`：加 decode、validate、权限缺失、边界/溢出用例；
6. 文档：更新 `PLUGIN-SPEC.md`、`PLUGIN-AUTHORING-GUIDE.md`，重新生成 Word，更新 `CHANGELOG.md`。

插件开发者教程见 [插件开发手册](PLUGIN-AUTHORING-GUIDE.md)，不要在这份手册里写面向普通用户的步骤。

## 6.5 升级包系统（v4.0.0 / v4.0.1）

- `Apps/Shared/UpdatePackage.swift`：SemVer、`update.json` 模型、安全 zip 解压、哈希/路径/版本/迁移校验；`looksLikeUpdate` 用于和插件 zip 共入口区分；
- `Apps/Shared/UpdateManager.swift`：`plan` → 快照 `Toolbox.app`/插件目录/迁移数据 → 应用 core 文件（只允许 `Contents/`）→ 安装插件（`preserveTrust`）→ 应用迁移 → 改 Info.plist 版本 → codesign+verify → 记录状态；失败恢复；`rollback` 恢复快照；
- 状态：`~/Library/Application Support/Toolbox/updates/state.json`；回滚快照：`updates/rollback/`（只保留一个）；大更新（major 增加）清除回滚；
- `Apps/ToolboxMain/Sources/UpdateController.swift`：设置页版本管理；v4.0.1 起安装确认合并重启选择「安装并重启 / 仅安装 / 取消」、回滚「回滚并重启 / 仅回滚 / 取消」，不再弹第二次重启框；`isUpdating` 期间抑制原生插件重复提示；界面不写死版本规则，只按当前状态/`plan.isMajor` 动态显示；`UpdateManager` 不依赖 UI；
- 升级包内插件禁止 `postInstall`；`removePlugins` 走 `PluginStore.removeForUpdate`（保留 Keychain；常规开关状态由升级快照恢复）；
- 升级联动插件：`installPreparedPackage(preserveTrust:true)` 只在旧版本已信任且权限未增加时保留信任；升级/移除插件会快照 `plugin.<id>.*` 状态键，回滚恢复 enabled/pinned/trusted/lastUsed；原生插件升级后重启；
- 版本/发版：`VERSION` 是单一版本源，`build-app.sh` 写入主 App 与 helper 的 Info.plist；`CHANGELOG.md` 记录；`make_update_package.py` 生成升级包；**交付升级时只在桌面放 zip，由用户导入版本管理，不自动应用**；
- 规范：[UPGRADE-PACKAGE.md](UPGRADE-PACKAGE.md)；生成工具：`tools/make_update_package.py`；
- 测试：SelfTest 的 `update system` / `update plugins/trust` / `update signed bundle` 覆盖哈希、版本、回滚、迁移、失败恢复与真实 codesign 更新。

## 6.6 ad-hoc 签名与辅助功能 TCC（重要）

- **根因**：ad-hoc 签名的 designated requirement 是裸 `cdhash`；`cdhash` 会把 `Info.plist`、helper 二进制和资源一起封签。改动 helper 的 Info/重新编译 helper 都会让原 Accessibility 授权条目静默失效（系统设置看起来仍开启，但 `AXIsProcessTrusted()` 为 false）。
- **规则**：
  - 只改主 App 的更新 **不要带** `Contents/Library/Helper/ToolboxAgent.app` 的二进制、Info 或资源；`UpdateManager.patchInfoVersion` 只写主 App 的 Info；
  - 只有 Agent 代码真正变更时才同时带 helper 二进制 + helper Info（及资源），并预期用户需要重新授权；
  - `build-app.sh` 不再随主版本覆盖 helper 的 `CFBundleShortVersionString`；helper Info 独立维护；
  - 升级包要修复老授权时，可以特意携带旧版 helper 二进制 + Info（如 4.0.2 携带 4.0.0 helper）。
- **授权失效处理**：设置页「辅助功能」区提供「打开系统设置」「修复授权…」；后者执行 `tccutil reset Accessibility local.toolbox.agent` 并引导用 `−` 删除旧条目、`+` 添加 `/Applications/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app`、重新开启开关。
- **系统设置 URL**：macOS 27 使用 `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility`，旧 URL 回退；`Permissions.openAccessibilitySettings()` 封装。
- **ad-hoc 稳定方案（v4.0.4 起）**：显式嵌入 `designated => identifier "local.toolbox.agent"`（helper）与 `identifier "local.toolbox.main"`（主 App）。`build-app.sh` / `install-apps.sh` 先签 helper 再签外层（外层不再 `--deep`）；`UpdateManager.signAndVerify` 同步。TCC 条目在授权时保存该 identifier requirement，之后 helper 代码再变也能匹配；代价是只按 bundle id 识别（同 bundle id 的 ad-hoc 包可继承授权）。Developer ID 仍是更安全的根治方案（本机 `security find-identity` 为 0）。
- **切换代价**：旧 TCC 条目仍是 cdhash requirement，升到 4.0.4 后需要最后一次重新授权；之后 helper 更新不再失效。
- **bootstrap 坑（v4.0.2 → v4.0.3）**：升级由当前运行的旧主 App 执行，旧 `UpdateManager` 仍会改 helper Info。4.0.2 被 4.0.1 应用后 helper 签名失效（`Info.plist=not bound`，CDHash 仍旧但无效）；4.0.3 由已更新的 4.0.2 应用，包内带旧的 4.0.0 helper 二进制+Info，升级后直接验 helper 的 `codesign --verify` 通过。以后发涉及 helper 的修复包，必须考虑“执行升级的旧版本行为”，并在临时副本验证 helper 签名。
- **TCC 列表中的两个 app**：`/Applications` 只有一个 `Toolbox.app`；`Contents/Library/Helper/ToolboxAgent.app` 是内嵌 helper，TCC 按 bundle 展示为第二个条目。真正需要辅助功能的是 **ToolboxAgent.app**；Toolbox.app 只是设置外壳。修复授权会清理两者的旧条目，重新添加时只需添加 ToolboxAgent。

## 7. UI 规范

- 只用 `ThemeTokens` 里的颜色/圆角/字体设计，不在视图里写死颜色；
- 卡片统一 `cardSurface`，按钮用 `PillButton` / `IconActionButton`；
- 面板展开态是**正方形**，尺寸 360–640（默认 428）；首页 3 列（窄屏 2 列），7–9 项自动压缩卡片高度，超过滚动；
- 文案一行优先，长文本 `lineLimit(1/2)` + `fixedSize(horizontal:false, vertical:true)`；
- 动画尊重 `accessibilityReduceMotion`；
- 新增交互要提供 `.help`，关键按钮补 `.accessibilityLabel`。

## 8. 调试

| 现象 | 排查 |
|---|---|
| 面板不出现 | 菜单栏 ▦ → 显示；或 `open -a ToolboxAgent --args --show` |
| 自动粘贴没反应 | 系统设置 → 隐私与安全性 → 辅助功能勾选 Agent；看底栏是否「已复制」 |
| 设置/面板数据不同步 | 检查对应 `DistributedNotificationCenter` 通知名与监听 |
| 插件导入失败 | 看设置页提示；检查 zip 根目录的 `plugin.json`、权限声明、是否为新版 zip；旧 `.toolboxplugin` 单文件已不支持 |
| 升级失败/回滚异常 | 先看 设置 → 诊断日志（或 `~/Library/Application Support/Toolbox/logs/toolbox.log`）；再核对版本管理状态与 `~/Library/Application Support/Toolbox/updates/state.json`；确认已安装版本与 `VERSION`/升级包版本；不要手删 `updates/rollback` |
| 启动 / Agent / 重启异常 | 设置 → 诊断日志 → 刷新；`App` / `Agent` / `Launcher` / `Restart` 分类记录启动退出、版本不匹配、启动超时与重启失败 |
| 更新后版本未变 | 需要重启设置 App + Agent（确认已选「安装并重启」，或手动退出后重开） |
| 签名失败 | 清 `xattr -cr`；确认 `build` 软链目标存在 |
| 数据异常 | Application Support 下 `.corrupt-*` 备份；不要直接删用户数据 |

## 8.5 发版与升级包流程

1. 修改 `VERSION`（如 4.0.2）与 `CHANGELOG.md`；
2. `./build-app.sh`，确认主 App/helper 版本与签名；
3. 小更新：用 `tools/make_update_package.py` 把新的 `Contents/MacOS/Toolbox`、helper、资源等打进 `.toolboxupdate.zip`；
4. 把 **一个 zip 放桌面**，不要替用户应用；由用户在设置→版本管理→导入升级包，自己选择「安装并重启 / 仅安装」；
5. 同 major 更新保留最近一个回滚点，v5 大更新不可回滚；发大版本前提醒用户；
6. 切到新版后验证版本号、插件、migrate 数据和回滚；更新插件时不要在升级包里放 `postInstall`。

## 9. 发布检查单

- [ ] `./build-app.sh` 通过，`Toolbox.app` 内嵌 helper 签名验证通过；
- [ ] 两个 `--self-test` 通过；
- [ ] 真机：展开/收起、正方形拖拽、滚轮、粘贴、闹钟、计时器、AI 发送、插件导入；
- [ ] `install-apps.sh` 后从 `/Applications` 启动；
- [ ] README / CHANGELOG / PLUGIN-SPEC / 插件开发手册 / 开发手册 与实现一致；
- [ ] 修改 `VERSION` + `CHANGELOG.md`，`build-app.sh` 写出的主 App/helper Info.plist 版本一致；
- [ ] 小更新：`make_update_package.py` 生成 zip → 只放桌面，由用户自己导入；不要自动安装；
- [ ] 升级包 self-test（update system / plugins/trust / signed bundle）通过；
- [ ] git 工作区干净。

## 10. 代码约定

- Swift 5 模式、macOS 14+，不引入第三方依赖；
- 共享能力放 `Apps/Shared`，进程专属放各自 `Sources`；
- 新持久化必须走 `StoreFile`；
- 跨进程事件统一登记到 `SharedKeys`；
- 不在视图 `body` 里做 Keychain / 磁盘重活，用缓存 + 通知刷新；
- 安全相关（shell、密钥、剪贴板）必须显式提示与降级。

## Beta 4 开发说明

[本轮开发与验证记录](BETA4.md)

### 设置导航

SettingsView.Page 负责导航。新增设置需在 Page、侧栏图标及内容分支中注册。表单状态由外层 SettingsView 保持，切页仅重置滚动位置。MainPreview 用隔离环境逐页出图。

### 首页布局

HomeLayout 在 ModuleCatalog.swift 定义。共享偏好 module.home.order、pinned、colors 按 moduleID 存储，过滤已移除和重复 ID，补齐新增模块。置顶与普通模块分组排序。重置仅影响布局，保留显隐和插件顺序。

### 动态模板

TextTemplate.isDynamic 缺省为 false，旧数据保持字面语义。TemplatePlan 单次展开 {{date}}、{{time}}、{{input:姓名}} 与 {{clipboard}}，最多 256 个变量，原文与结果各限 1 MiB。字段按名称去重。只有确认后才读剪贴板，填充值不写入模板或日志，沿用 PasteService。

### 计算器

Calc 仍用受限递归下降，幂右结合，三角函数以弧度计算，ln、log 分别为自然和常用对数。ConversionKind 统一处理线性换算和温度偏移。CalculationHistory 归 PanelModel 持有，仅留在内存，不随收起丢失。

### 悬浮球和视觉微调

SharedKeys.ballAutoHide 默认关闭。BallDock 在显示器可用区域左右 22 pt 内吸附，离开 0.8 秒后将窗口收至 16 pt 宽，悬停恢复，避免跨屏覆盖。保留展开前停靠点，拖动展开面板后解除。滚轮忽略惯性，仅遍历已开启的内置模块。

### 悬浮窗保留原样

默认卡片保持原版样式，仅在用户指定颜色或置顶时反映对应偏好。布局自检关闭跨进程通知。

### 应用图标与设置配色

设置页跟随 macOS 系统外观。accentHex 仍专用于悬浮窗。tools/MakeIcon.swift 输出 AppIcon.iconset，使用 iconutil -c icns 将其编译为 Resources/AppIcon.icns。升级包应包含主应用和 helper 的图标及本地化。

### Beta 4 验证注意事项

签名升级测试需要从统一包运行内嵌 Agent，单独构建 Agent 缺少宿主。设置预览使用 --self-test，分别指定环境变量 TOOLBOX_LANGUAGE=zh-Hans 和 TOOLBOX_LANGUAGE=en，结果会覆盖同名文件。预览中自定义主题页与深色模式分别为 preview-settings-custom.png、preview-settings-dark.png。模板数据读写兼容旧版本，但旧版本重新保存会丢弃新增动态标志。

### 修订一 · 拖动

ModuleReorder 为每个窗口维护独立的命中区域。ModuleDragSurface 在窗口坐标中处理左键事件，超过 5 pt 判为拖动。落点使用静止的槽位，避免拖动的卡片遮挡目标。未命中取消，不打开卡片。

### 修订一 · 控件与设置

ToolSegments 遵从减少动态效果与减少透明度偏好。支持时用 glassEffect，旧系统回退材质，扁平主题使用中性色。侧栏图标直接读取 Bundle.main 内的 AppIcon.icns。设置自检在隔离偏好上模拟拖动名称，面板自检验证实际 NSWindow 事件。

### 修订一 · 预览对比度

设置页使用系统侧栏和表单，悬浮窗的分段选择保留可见底色。检查 preview-settings、preview-settings-dark、preview-settings-flat 和两种计算器预览，确保选中项、图标在离屏快照中均清晰。

### 修订一 · 回归检查

- 分段选择动画为 0.17 秒。语言状态在构造时初始化，设置预览等待 0.30 秒后截图，避免在首帧切换中截取半途位置。
- 运行面板自检时核查 module drag 的 moved、cancel 和 click。滚动容器可能返回超出单个槽位的 visibleRect，落点须取它与 bounds 的交集。设置自检应输出 module row drag moved=true。
- 在非 iCloud 同步的临时目录合并和签名两个程序，避免同步服务回写 FinderInfo。两个压缩包需重新生成校验值。修订一沿用 Beta 4 版本号，只在较早版本的独立副本上验证升级与回退。


## 悬浮窗本地化（Beta 10）

- 用户可见的固定提示使用 `L10n.t`，动态消息使用 `L10n.format`，在拼接文件名、状态码或错误详情前翻译格式串。第三方返回内容和用户数据不得作为格式串。
- 分别使用 `TOOLBOX_LANGUAGE=en` 和 `TOOLBOX_LANGUAGE=zh-Hans` 跑主程序与内嵌 Agent 自检。确认 `agent localization` 通过，升级包里两个进程的英文资源一致。系统和第三方错误可能保留来源语言。
- 日志脱敏自检覆盖 `accessKey` 和 `authKey` 及其常见变体。调用方仍须避免传入凭据和业务数据。

## 诊断日志（Beta 9）

- 两个进程使用共享偏好 `SharedKeys.detailedDiagnostics`，默认关闭。通过 `AppLog.trace` 建立每次操作独占的记录，在所有返回路径结束时调用一次 `finish()`。关闭后正在执行的操作也会在入队前复查开关。
- 操作名仅用 `DiagnosticOperation` 和内置动作类型。请求编号由本机生成。不得传入用户输入、密钥、账号、插件字段值、命令、输出、响应正文或原始错误。原生插件只接受 NativeLogEvent 中的四种固定事件，必须完整匹配。脱敏规则仅作第二层保护。
- `DiagnosticLogView` 在后台读取两个文件，以最近记录优先。级别和搜索条件取交集，三位数字定位 HTTP 状态。复制复用当前快照和顺序，不二次读盘。清空需确认，包含备份。
- 自检用临时目录和模拟日志。Agent 的 diagnostic privacy、diagnostic filters and copy、diagnostic concurrent requests 及原有 app log store 覆盖凭据、旧记录、超时、取消、并发、轮转与文件权限。设置预览同时覆盖 772 × 520 深色窗口。

- 详细事件在后台串行队列写入，跨进程锁仍保护轮转和追加。读取、清空与正常退出按队列顺序等待已提交事件。异常退出可能丢失尚未写入的末尾记录。无法解析的行只展示和复制警告占位。
- 诊断自检使用独立偏好域，覆盖默认关闭、开启、进行中关闭、文件锁竞争、先脱敏再截断与跨文件残行。插件 HTTP 在完成回调中统一判定结果，60 秒保护定时器只请求取消。

## Beta 8 设置窗口

- 在 `SettingsView.Page` 定义页面，并在 `sidebar` 和右侧内容分支注册。侧栏采用 `List(selection:)` 和系统侧栏样式，表单使用 `Form`、`Section` 和 `.grouped`。日志页保留单独滚动区，确保筛选栏和底部按钮始终可见。
- 设置页使用系统颜色，跟随 macOS 浅色和深色外观。悬浮窗的强调色和主题预览独立，切换时不更改设置窗口的样式。
- 新增设置时维护 `Resources/en.lproj/Localizable.strings`。主程序以中英文分别运行自检。检查八页深浅色预览、AI 同步与登录项状态、772 × 520 日志窗口和两种尺寸下的模块拖动。预览的登录项状态来自模拟数据。
- 源码安装备份从 Beta 7 开始写到 `backups/installs.noindex/`。保留历史备份和更新回滚目录。发布后按 [发布流程](RELEASE.md) 清理中间构建。
