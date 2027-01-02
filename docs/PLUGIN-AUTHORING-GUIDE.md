# 工具箱插件开发手册

> 适用于 Toolbox v4.2.0 正式版，插件协议版本为 1。本文以 Swift 脚本为例，介绍如何创建、测试和分享插件。
>
> [完整协议](PLUGIN-SPEC.md) · [示例插件](plugins/) · [原生插件 SDK](plugin-sdk/) · [升级包规范](UPGRADE-PACKAGE.md) · [Word 版手册](PLUGIN-AUTHORING-GUIDE.docx)

## 0. 选择插件类型

- **声明式插件**用 `plugin.json` 描述字段、按钮和操作。只用内置动作时，编写 JSON 即可。可以用 `modules` 添加多个首页模块。
- **脚本插件**通过 `run_script` 调用包内脚本。运行环境需要能找到对应的解释器。例如，本手册的示例需要 Swift 命令行工具。
- **原生插件**通过预编译的 arm64 动态库提供自定义界面，与悬浮窗在同一进程运行。

包内脚本和原生代码需要「完全信任」。普通表单和内置动作通常无需开启这项授权。

## 1. 包结构

```
MyPlugin.zip
├── plugin.json              # 必需，建议放在根目录
├── scripts/
│   ├── main.swift           # 可选，示例使用的 Swift 脚本
│   └── install.sh           # 可选：postInstall 安装脚本
├── native/
│   └── MyPlugin.dylib       # 可选：原生 Swift 插件
└── resources/
    └── hello.txt            # 资源可以放任意目录
```

规则：

- `plugin.json` 在 zip 根目录（或唯一顶层文件夹内）；
- 主 Swift 脚本推荐固定为 `scripts/main.swift`，动作里写 `"script": "scripts/main.swift"`；
- 资源文件/子目录位置不限，脚本用 `TOOLBOX_PLUGIN_DIR` 访问；
- 不需要 README 或额外说明文件，插件包只放运行需要的文件；
- 单个 zip ≤ 50MB、解压后 ≤ 100MB、≤ 2000 个文件；拒绝 `..`、绝对路径、符号链接；
- 文件名建议使用 ASCII，避免 zip 中文编码兼容问题；插件显示名/文案可以用中文。

---

## 2. 用 Swift 生成问候语

### 2.1 创建 plugin.json

```json
{
  "schemaVersion": 1,
  "id": "com.example.swifthello",
  "name": "Hello Plugin",
  "version": "1.0.0",
  "author": "you",
  "description": "Run main.swift and show the result.",
  "icon": "shippingbox",
  "tint": "F59E0B",
  "permissions": ["shell"],
  "fields": [
    { "id": "name", "label": "Name", "kind": "text", "defaultValue": "World" }
  ],
  "actions": [
    {
      "id": "run",
      "title": "Run main.swift",
      "kind": "run_script",
      "script": "scripts/main.swift",
      "interpreter": "swift",
      "arguments": ["{{name}}"]
    }
  ],
  "layout": {
    "type": "vstack",
    "spacing": 8,
    "children": [
      { "type": "text", "text": "Hello Plugin", "style": "title" },
      { "type": "field", "field": "name" },
      { "type": "button", "action": "run" },
      { "type": "output" }
    ]
  }
}
```

### 2.2 scripts/main.swift

```swift
import Foundation

let name = CommandLine.arguments.dropFirst().first ?? "World"
let dir = ProcessInfo.processInfo.environment["TOOLBOX_PLUGIN_DIR"] ?? "."
let resource = (try? String(contentsOfFile: dir + "/resources/hello.txt", encoding: .utf8)) ?? ""
print("Hello, \(name)!")
print(resource)
```

### 2.3 打包导入

1. 把 `plugin.json` 和 `scripts/` 一起压缩成 ZIP。示例会尝试读取 `resources/hello.txt`，可以附上这个文件，也可以省略。
2. 打开「设置 → 插件 → 导入插件 / 升级包…」，选择 ZIP。核对权限和脚本源码。这个示例使用 `run_script`，运行时需要「完全信任」。
3. 在插件列表启用 Hello Plugin，打开首页卡片，点「Run main.swift」。保留默认输入时，输出区第一行应为 `Hello, World!`。

---

## 3. plugin.json 字段

后文以字段名开头的 JSON 片段需合并到 `plugin.json` 的最外层对象中。已有同名字段时，请合并内容，避免重复定义。

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `schemaVersion` | Int | 是 | 当前 `1` |
| `id` | String | 是 | 小写反向域名，如 `com.example.swifthello` |
| `name` | String | 是 | 显示名 |
| `version` | String | 是 | 版本号 |
| `author` / `description` | String | 否 | 作者 / 说明 |
| `icon` | String | 否 | SF Symbol |
| `tint` | String | 否 | 6 位十六进制颜色 |
| `permissions` | [String] | 是 | 见下表 |
| `fields` | [Field] | 是 | 主页面输入字段，可为空 |
| `actions` | [Action] | 是 | 主页面动作，至少一个 |
| `layout` | Layout | 否 | 主页面自由布局 |
| `modules` | [Module] | 否 | 额外首页模块/页面 |
| `native` | Native | 否 | 原生 Swift 插件（dylib + 入口类 + 模块元数据） |
| `postInstall` | String | 否 | zip 包安装脚本相对路径 |
| `resignHost` | Bool | 否 | 安装脚本改宿主后自动重签名 |

### 权限

| 权限 | 允许 |
|---|---|
| `network` | HTTP 请求 |
| `clipboard` | 复制/粘贴/读剪贴板 |
| `files` | 文件读写/选择器 |
| `shell` | Shell、`run_script`、`postInstall` |
| `apps` | 打开应用 |
| `notifications` | 系统通知 |
| `speech` | 朗读 |
| `shortcuts` | 运行快捷指令 |
| `native` | 加载原生 dylib（必须完全信任） |

> `run_script` / `postInstall` 必须声明 `shell`，并且用户要开启「完全信任」。

### 字段类型

`text` / `textarea` / `number` / `secret` / `select` / `toggle` / `date` / `slider` / `color`。

---

## 4. 动作

| 动作 | 作用 |
|---|---|
| `open_url` / `open_path` / `open_app` | 打开链接/文件/应用 |
| `copy` / `paste` / `read_clipboard` | 剪贴板 |
| `show_text` | 显示结果 |
| `http` | HTTP 请求 |
| `shell` | 执行命令（标准模式每次确认） |
| `read_file` / `write_file` / `choose_file` / `save_file` | 文件 |
| `notify` / `speak` | 通知 / 朗读 |
| `transform` / `script` | 文本处理 / 脚本链 |
| `sequence` / `branch` | 顺序 / 条件流程 |
| `open_settings` / `run_shortcut` | 系统设置 / 快捷指令 |
| `run_script` | 运行包内 Swift/Python/Shell 等脚本（需完全信任） |

### run_script

```json
{
  "id": "run",
  "title": "Run main.swift",
  "kind": "run_script",
  "script": "scripts/main.swift",
  "interpreter": "swift",
  "arguments": ["{{name}}"]
}
```

- `script`：包内相对路径；
- `interpreter`：`sh` / `bash` / `zsh` / `python3` / `node` / `swift` / `ruby` / `osascript`；
- 环境变量：`TOOLBOX_PLUGIN_DIR`、`TOOLBOX_PLUGIN_OUTPUT`、`TOOLBOX_APP_BUNDLE`；
- 工作目录是插件 `output/`，超时 120 秒，输出上限 1MB。

---

## 5. 自定义首页模块（modules）

插件可以往工具箱首页增加新的卡片和页面：

```json
"modules": [
  {
    "id": "dashboard",
    "title": "Dashboard",
    "subtitle": "由插件新增的首页模块",
    "icon": "square.grid.2x2",
    "tint": "10B981",
    "fields": [
      { "id": "note", "label": "Note", "kind": "text" }
    ],
    "actions": [
      { "id": "show", "title": "Show", "kind": "show_text", "text": "{{note}}" }
    ],
    "layout": {
      "type": "vstack",
      "children": [
        { "type": "text", "text": "Dashboard", "style": "title" },
        { "type": "field", "field": "note" },
        { "type": "button", "action": "show" },
        { "type": "output" }
      ]
    }
  }
]
```

- 模块 id 在插件内唯一；
- 模块使用 manifest 的 `permissions` 与信任状态；
- 每个模块有自己的 fields / actions / layout，校验规则和主页面一致；
- 首页会多出模块卡片，点开进入模块页面；
- 模块字段值单独存 `values-<module-id>.json`。

---

## 5.1 用原生 Swift 插件自定义界面

如果声明式字段/布局不够，插件可以携带预编译 dylib，直接用 SwiftUI / AppKit 做界面。

### SDK

复制 [docs/plugin-sdk/ToolboxPluginSDK.swift](plugin-sdk/ToolboxPluginSDK.swift) 到工程，插件入口：

```swift
import AppKit
import SwiftUI

@objc(MyNativePlugin)
final class MyNativePlugin: NSObject, ToolboxNativePlugin {
    func makeViewController(moduleID: String, context: ToolboxPluginContextProtocol) -> NSViewController? {
        guard moduleID == "clock" else { return nil }
        return NSHostingController(rootView: MyClockView(context: context))
    }
}
```

### plugin.json

```json
{
  "schemaVersion": 1,
  "id": "com.example.nativeclock",
  "name": "Native Clock",
  "version": "1.0.0",
  "permissions": ["native"],
  "fields": [],
  "actions": [],
  "native": {
    "dylib": "native/NativeClock.dylib",
    "entryClass": "NativeClockPlugin",
    "apiVersion": 1,
    "modules": [
      { "id": "clock", "title": "Native Clock", "icon": "clock.fill", "tint": "0EA5E9" }
    ]
  }
}
```

### 编译

```bash
swiftc -emit-library -o native/MyNativePlugin.dylib \
  scripts/main.swift docs/plugin-sdk/ToolboxPluginSDK.swift \
  -framework AppKit -framework SwiftUI
```

### 上下文 API

`ToolboxPluginContextProtocol` 提供：

- `pluginID` / `pluginName` / `themeName` / `accentHex`
- `panelWidth` / `panelHeight`
- `pluginDirectoryPath` / `dataDirectoryPath`
- `setStatus(_:)` / `openURL(_:)` / `copyToClipboard(_:)`
- `requestPanelHeight(_:)` / `log(_:)`

原生插件在完全信任后才会加载，和宿主同进程执行；一个 dylib 可以通过多个 `native.modules` 提供多张首页卡片。`entryClass` 必须是全局唯一类名，建议带插件前缀（同名类会被拒绝）。当前只支持 arm64，不做崩溃隔离——插件崩溃会导致面板/Agent 退出，只加载自己信任的插件。

更新/替换原生插件后，设置页会检测到 dylib 变化并询问是否重启工具箱；点「现在重启」会同时重启设置 App 和 Agent，选「稍后」则本次不再提醒。

## 5.2 通过升级包发布插件更新

Toolbox v4.0.0+ 的升级包可以带 `plugins/*.zip`，一次更新同时升级多个插件：

- 升级包格式见 [UPGRADE-PACKAGE.md](UPGRADE-PACKAGE.md)；
- 升级包里的插件 zip **不能带 `postInstall`**（升级包按声明式规则执行，不跑安装脚本）；
- 新插件默认停用，需要用户自行开启；已有插件更新时，若旧版本已信任且权限没有增加，会保留信任；权限增加则要求重新信任；
- 原生插件同样可以随升级包更新；更新后需要重启工具箱（升级确认/重启流程会处理）；
- 通过升级包移除插件时保留钥匙串中的密钥。回滚会恢复更新前的插件文件和启用、置顶、信任状态。
- 插件版本（`plugin.json` 的 `version`）继续由作者自行维护；升级包的版本号是 Toolbox 的 `version`。

## 6. 自由布局（layout）

```json
"layout": {
  "type": "vstack",
  "spacing": 8,
  "children": [
    { "type": "text", "text": "Title", "style": "title" },
    { "type": "grid", "columns": 2, "children": [
      { "type": "field", "field": "name" },
      { "type": "field", "field": "mode" }
    ] },
    { "type": "hstack", "children": [
      { "type": "button", "action": "run" },
      { "type": "button", "action": "copy" }
    ] },
    { "type": "output" }
  ]
}
```

容器：`vstack` / `hstack` / `grid`；叶子：`field` / `button` / `text` / `divider` / `spacer` / `output` / `image`。最多嵌套 8 层；有 layout 时字段必须全部放进去。

### 模板变量

`{{字段id}}`、`{{output}}`、`{{date}}`、`{{time}}`、`{{datetime}}`、`{{clipboard}}`、`{{uuid}}`、`{{home}}`、`{{username}}`、`{{os}}`、`{{app_version}}`、`{{plugin_dir}}`、`{{plugin_output}}`。

---

## 7. 安装脚本与修改工具箱

### 7.1 postInstall

zip 包可以带安装脚本，只有导入时勾选「完全信任」才执行：

```json
"postInstall": "scripts/install.sh",
"permissions": ["shell"]
```

脚本按扩展名选择解释器（`.py`→python3、`.js`→node、`.swift`→swift、`.rb`→ruby，其他按 sh），工作目录是插件 output/，可访问：

- `TOOLBOX_PLUGIN_DIR`
- `TOOLBOX_PLUGIN_OUTPUT`
- `TOOLBOX_APP_BUNDLE`

### 7.2 修改工具箱本体

如果安装脚本会修改 `Toolbox.app`，请在打包前将以下字段加入 `plugin.json`。

```json
"resignHost": true
```

启用此选项后，只要安装脚本已运行且插件仍是同一版本，工具箱就会尝试为内嵌 Agent 和主程序重新签名并验证，即使脚本报错或超时也会尝试。请分别检查脚本结果和签名状态。

> 修改宿主属于高风险操作，只对可信插件开启；ad-hoc 签名下重新签名仍可能影响辅助功能等系统授权。

---

## 8. 导入、升级与分享

- **导入**　在「设置 → 插件 → 导入插件 / 升级包…」选择 ZIP。确认页会列出权限、操作、域名和安装脚本。新插件默认停用，启用后才会出现在首页。
- **手动更新**　保持插件 `id` 不变，提高 `version`，重新导入。工具箱会保留本机字段值和 `output/`。如果新增了权限，插件将停用。重新导入需重新确认「完全信任」。
- **分享**　用插件列表中的「导出」生成 ZIP。默认排除 `values*.json` 和 `output/`。分享前还要检查清单、脚本和资源中是否包含密钥、私人路径或用户数据。

## 9. 权限与安全

- 标准模式下，`http` 仅允许公网请求，`read_file` 由用户选文件，`write_file` 仅写入插件的 `output/`，`shell` 逐次确认。
- 「完全信任」允许访问本机和内网、按路径读写文件、免确认执行 Shell 命令。实际访问仍受 macOS 权限限制。插件仍需声明相应权限。
- 信任状态仅保存在本机。包含原生模块的插件须在导入时授予「完全信任」。安装脚本也只在本次导入已授权时执行。

## 10. 排错

### 用诊断日志定位失败的动作

1. 在「设置 → 诊断日志」开启「详细诊断」，复现问题后刷新列表。按级别筛选，或用请求编号定位单次操作。
2. 搜索 `plugin.http` 查看网络请求，输入 `429` 查找限流响应。搜索 `plugin.shell`、`plugin.run_script` 或 `plugin.postInstall` 查看退出码、超时和取消状态。
3. 点「复制筛选结果」，分享前检查内容。排查完成后关闭详细诊断。该功能默认关闭。

原生插件可调用 `context.log("toolbox.ready")`。开始、完成和失败时分别传入 `toolbox.started`、`toolbox.completed` 和 `toolbox.failed`。搜索 `plugin.native.` 即可查看。事件名必须完整匹配，附带参数或其他文字的消息会被丢弃。

宿主会隐藏无法解析的日志行，并过滤 `accessKey`、`authKey` 等凭据。插件应避免输出任何密钥或用户数据。运行器提示跟随工具箱的界面语言，插件提供的标题、按钮和输出由插件作者负责本地化。

### 常见问题

| 现象 | 处理 |
|---|---|
| 导入失败 | 看确认页错误；JSON 用 `python3 -m json.tool` 验证 |
| 找不到 main.swift | 确认 `scripts/main.swift` 存在，`script` 路径一致 |
| 按钮执行失败 | 检查完全信任、`shell` 权限、脚本路径、工具链（如 Swift） |
| 资源读不到 | 用 `TOOLBOX_PLUGIN_DIR` / `{{plugin_dir}}` 拼接，注意包内相对路径 |
| 首页没有模块 | 检查 `modules`、模块 id 唯一、插件已启用 |
| 安装脚本没跑 | 必须导入时勾选完全信任；看设置页状态 |
| 修改宿主后打不开 | 先恢复可用的应用副本，再按第 7 节检查脚本和重签结果 |

---

## 11. 发布清单

- [ ] `id` 唯一、小写反向域名；
- [ ] 如有脚本，确认路径与动作声明一致。
- [ ] 资源路径全部相对包目录；
- [ ] 只声明必要权限；
- [ ] 已从最终的 `.toolboxplugin.zip` 导入插件并测试各项操作。
- [ ] 已检查清单、脚本和资源，确认不含个人密钥或隐私数据。
- [ ] 需要修改工具箱本体时，明确告知用户「完全信任」风险。
