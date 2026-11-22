# 工具箱开发手册

> **这份文档给“工具箱源代码开发者”（我们/贡献者）看**：改 Swift 代码、加内置模块、调数据与构建、发版本。
>
> 只想做插件、不改源代码？请看 [插件作者指南](PLUGIN-AUTHORING-GUIDE.md)。
>
> 目标：30 分钟内跑起来，并按统一规范扩展。
> 相关文档：[插件协议](PLUGIN-SPEC.md) · [插件作者指南](PLUGIN-AUTHORING-GUIDE.md) · [开发日志](../DEVLOG.md) · [README](../README.md)

---

## 1. 项目结构

```
toolbox/
├── Apps/
│   ├── Shared/                 # 两个 target 共享
│   │   ├── Theme.swift         # ThemeKind / ThemeTokens / PanelMetrics
│   │   ├── DesignSystem.swift  # IconTile / PillButton / cardSurface
│   │   ├── SharedKeys.swift    # UserDefaults suite + 通知名
│   │   ├── ModuleCatalog.swift # 内置六模块目录（单一事实源）
│   │   ├── PluginManifest.swift# 插件协议 v1
│   │   ├── PluginStore.swift   # 插件安装/启停/导出
│   │   ├── AIConfig.swift      # AI 配置 + 地址归一化
│   │   ├── StoreFile.swift     # schemaVersion 信封 + 损坏备份
│   │   └── Permissions.swift / Keychain.swift
│   ├── ToolboxAgent/           # LSUIElement 常驻 + 悬浮面板
│   │   └── Sources/
│   │       ├── PanelController.swift  # 窗口、拖动、缩放、粘贴、通知
│   │       ├── PanelView.swift        # 首页网格 / 模块页 / 管理态
│   │       ├── Models.swift           # PanelModel / PanelActions / ModuleKind 扩展
│   │       ├── PluginRunnerView.swift # 插件运行器
│   │       ├── AIChatView.swift / AIService.swift / MarkdownView.swift
│   │       ├── Alarm* / Timer* / Paste* / Launcher*
│   │       └── SelfTest.swift         # 无 GUI 自检 + 预览图
│   └── ToolboxMain/            # 设置窗口
│       └── Sources/ToolboxMainApp.swift
├── docs/
│   ├── PLUGIN-SPEC.md          # 插件协议
│   ├── DEVELOPER-HANDBOOK.md   # 本文
│   ├── history/                # 历史审查归档
│   ├── research/               # 调研笔记
│   └── assets/                 # 预览图
├── build-agent.sh / build-main.sh / install-apps.sh
├── project.yml                 # xcodegen 唯一事实源
└── DEVLOG.md
```

## 2. 进程与生命周期

| 进程 | 形态 | 职责 |
|---|---|---|
| `ToolboxAgent` | `LSUIElement`、菜单栏 ▦、`NSPanel(.nonactivatingPanel)` | 悬浮面板、六个模块、插件、闹钟弹窗、计时器 |
| `ToolboxMain` | 普通窗口 App | 设置、主题、模块开关、AI 配置、插件管理、导入导出 |

- 关闭主 App 不影响 Agent；`⌘⇧Space` 切显示/隐藏。
- 两个进程通过 `UserDefaults(suiteName: "local.toolbox.state")` 共享配置，通过 `DistributedNotificationCenter` 发事件（主题、模块、插件、AI 配置、显隐）。
- **密钥不经 IPC**：Key 只由 Agent 写入 Keychain；主 App 只读状态。

## 3. 数据与存储

| 数据 | 位置 | 格式 |
|---|---|---|
| 配置 | `UserDefaults(local.toolbox.state)` | 标量/布尔 |
| 模板 / 启动项 / 闹钟 / AI 对话 | `~/Library/Application Support/Toolbox/modules/<module>/*.json` | `{"schemaVersion":1,"data":[...]}` |
| 插件 | `~/Library/Application Support/Toolbox/plugins/<id>/plugin.json` | `PluginManifest` |
| API Key | Keychain（`local.toolbox.ai` / `apiKey`） | 字符串 |
| 备份 | `~/Library/Application Support/Toolbox/backups/` | 安装前旧 App |

- `StoreFile` 统一信封：旧裸 JSON 自动升级；解码失败先备份 `.corrupt-<时间戳>.json`。
- 新增字段必须 `decodeIfPresent` 并提供默认值，保持向后兼容。

## 4. 构建 / 运行 / 验证

```bash
cd ~/Desktop/toolbox

./build-agent.sh && ./run-agent.sh     # 悬浮窗
./build-main.sh  && ./run-main.sh      # 设置
./build-agent.sh && ./build-main.sh && ./install-apps.sh  # 安装到 /Applications

# 无 GUI 自检（同时生成预览图到仓库根目录）
build/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test
build/ToolboxMain.app/Contents/MacOS/ToolboxMain --self-test
```

- 构建产物经 `build` 软链到 `~/Library/Caches/ToolboxBuild`，避开 Desktop 的 Finder 元数据破坏签名。
- Xcode 工程：`project.yml` 是唯一事实来源；改完执行  
  `.tools/xcodegen/xcodegen/bin/xcodegen generate --spec project.yml`。
- `--self-test` 覆盖：面板尺寸/正方形、主题、AI 会话隔离、旧数据迁移、闹钟过去时间、粘贴结果、baseURL、插件协议、计算器百分比、导出不含 Key 等。

## 5. 新增一个内置模块

内置模块是 SwiftUI 视图，适合“需要深度系统能力”的功能；普通功能优先做成插件。

1. `Apps/Shared/ModuleCatalog.swift`：加 `ModuleKind` case，补 `title / homeSubtitle / symbol / tint / moduleID`；
2. `PanelView.detail(_:)`：加对应视图分支；
3. `badge(for:)`：可选，补卡片底部活数据；
4. 数据持久化：用 `StoreFile` 信封 + 独立目录，参考 `PasteStore`；
5. 设置页：模块列表从 `ModuleKind.allCases` 自动生成，无需手写；
6. 加到 `SelfTest` 预览（`ModuleKind.allCases` 循环会自动渲染）；
7. 跑 build + self-test，更新 README 能力表与 DEVLOG。

## 6. 新增一个插件（推荐方式）

插件是 JSON，不需要重新编译，适合分享。完整字段见 [PLUGIN-SPEC.md](PLUGIN-SPEC.md)。

1. 复制 `docs/plugins/com.example.hello.toolboxplugin` 改写；
2. `id` 用反向域名、`schemaVersion: 1`；
3. 声明 `permissions`（`network/clipboard/files/shell`）；
4. 用 `fields` 收集输入，动作字符串里用 `{{字段id}}`；
5. 保存为 `.toolboxplugin`；
6. 主 App → 插件 → 导入；调试可看输出区错误；
7. 通过 `docs/plugins/` 分发或直接发给别人。

插件执行模型：

```
PanelView 点击插件卡片
  → PanelModel.activePluginID
  → PluginRunnerView(manifest)
  → 用户填字段 → 点动作
  → 权限检查 → PluginTemplate 展开变量 → 宿主执行动作
```

**不要**在插件里期待任意代码执行；需要新动作类型时改 `PluginManifest` + `PluginRunnerView`，并提升协议文档。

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
| 插件导入失败 | 看设置页提示；用 `python3 -m json.tool` 验证 JSON；检查权限声明 |
| 签名失败 | 清 `xattr -cr`；确认 `build` 软链目标存在 |
| 数据异常 | Application Support 下 `.corrupt-*` 备份；不要直接删用户数据 |

## 9. 发布检查单

- [ ] `./build-agent.sh`、`./build-main.sh` 通过；
- [ ] 两个 `--self-test` 通过；
- [ ] 真机：展开/收起、正方形拖拽、滚轮、粘贴、闹钟、计时器、AI 发送、插件导入；
- [ ] `install-apps.sh` 后从 `/Applications` 启动；
- [ ] README / DEVLOG / PLUGIN-SPEC 与实现一致；
- [ ] 版本号与 Info.plist 一致；
- [ ] git 工作区干净。

## 10. 代码约定

- Swift 5 模式、macOS 14+，不引入第三方依赖；
- 共享能力放 `Apps/Shared`，进程专属放各自 `Sources`；
- 新持久化必须走 `StoreFile`；
- 跨进程事件统一登记到 `SharedKeys`；
- 不在视图 `body` 里做 Keychain / 磁盘重活，用缓存 + 通知刷新；
- 安全相关（shell、密钥、剪贴板）必须显式提示与降级。
