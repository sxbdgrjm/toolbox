# 工具箱插件开发手册

> 给做插件的人：不需要改工具箱源代码，也不需要 Xcode。
> 一个插件就是一个 **zip 包**，里面有 `plugin.json`、脚本和资源文件；工具箱导入后渲染界面、执行脚本。
>
> 协议完整字段：[PLUGIN-SPEC.md](PLUGIN-SPEC.md) · 升级包规范：[UPGRADE-PACKAGE.md](UPGRADE-PACKAGE.md) · 示例包：[docs/plugins/](plugins/) · Word 版：[PLUGIN-AUTHORING-GUIDE.docx](PLUGIN-AUTHORING-GUIDE.docx)

---

## 0. 先说清楚插件是什么

插件不是只能加一个按钮的配置。它可以：

- 自定义首页卡片、字段、按钮、布局和输出区；
- **新增自己的首页模块**（`modules`），让工具箱多出新的页面；
- 带 `scripts/main.swift`、Python、Shell、任意资源文件；
- 在全信任模式下读写任意文件、访问本机/内网 HTTP、执行脚本；
- 通过 `postInstall` 安装脚本修改工具箱本体（可选自动重新签名）。

---

## 1. 包结构

```
MyPlugin.zip
├── plugin.json              # 必需，必须在根目录
├── scripts/
│   ├── main.swift           # 约定位置：主程序 / 原生插件源码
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

## 2. 五分钟写第一个插件

### 2.1 plugin.json

```json
{
  "schemaVersion": 1,
  "id": "com.example.hello",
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

1. 把文件夹压成 zip；
2. 打开 `Toolbox.app` → 设置 → 插件 → 导入插件包…；
3. 选择 zip，勾选「完全信任」（`run_script` 必须）；
4. 导入后启用，打开卡片运行。

---

## 3. plugin.json 字段

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `schemaVersion` | Int | 是 | 当前 `1` |
| `id` | String | 是 | 小写反向域名，如 `com.example.hello` |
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

## 5.5 原生 Swift 插件（真正自定义 UI）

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

## 5.6 通过升级包发布插件更新

Toolbox v4.0.0+ 的升级包可以带 `plugins/*.zip`，一次更新同时升级多个插件：

- 升级包格式见 [UPGRADE-PACKAGE.md](UPGRADE-PACKAGE.md)；
- 升级包里的插件 zip **不能带 `postInstall`**（升级包按声明式规则执行，不跑安装脚本）；
- 新插件默认停用，需要用户自行开启；已有插件更新时，若旧版本已信任且权限没有增加，会保留信任；权限增加则要求重新信任；
- 原生插件同样可以随升级包更新；更新后需要重启工具箱（升级确认/重启流程会处理）；
- 回滚会恢复更新前的插件文件及 enabled / pinned / trusted 状态；移除插件不会删 Keychain 密钥；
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

安装脚本可以修改 `Toolbox.app` 内的文件。修改后在 `plugin.json` 加：

```json
"resignHost": true
```

脚本成功后工具箱会自动 `codesign --deep` 重新签名；不加则不会重签，需要你自己处理签名。

> 修改宿主属于高风险操作，只对可信插件开启；ad-hoc 签名下重新签名仍可能影响辅助功能等系统授权。

---

## 8. 导入、升级、分享

- 导入：设置 → 插件 → 导入插件包… → 选择 `.zip` / `.toolboxplugin.zip`；
- 新插件默认停用，导入确认页会列出权限、动作、域名、安装脚本；覆盖已有插件时，只有原本已启用且本次没有任何新增权限才会保留启用；
- 重新导入会清除「完全信任」，需要重新授权；
- 升级保持 `id` 不变、提升 `version`；旧 `values.json`、全部 `values-<module-id>.json` 与 `output/` 都会保留；
- 分享整个 zip 即可；导出默认排除 `values*.json` / `output/`，不要手动包含个人 Key、私有路径或用户数据。

---

## 9. 权限与安全

- 标准模式：公网 HTTP、用户选文件、插件 output/ 写文件、Shell 每次确认；
- 完全信任：任意路径、本机/内网 HTTP、Shell 免确认、`run_script`、`postInstall`；
- 信任是用户本地授权，不随插件导出；重新导入/卸载清除；
- 标准声明式插件不能加载动态库或注入 Swift 代码；完全信任后的原生插件（dylib）与 `run_script` / Shell 是明确例外；
- 修改宿主会破坏 ad-hoc 签名，`resignHost` 可自动重签。

---

## 10. 排错

### 用诊断日志定位失败的动作

从工具箱 v4.2.0-beta.06 起，可在「设置 → 诊断日志」开启「详细诊断」。Beta 10 可在设置侧栏的「系统与维护」分组找到诊断日志。详细诊断默认关闭，排查完成后可以关掉。

- 先开启详细诊断，再执行一次出错的动作。回到日志页点刷新，按错误或警告筛选。
- 搜索 \`plugin.http\` 查看网络请求。输入 \`429\` 查找限流响应。用请求编号查找同一条记录，避免把相邻请求混淆。
- 搜索 \`plugin.shell\`、\`plugin.run_script\` 或 \`plugin.postInstall\` 查看命令、包内脚本或安装脚本的结果。查看退出码时也要核对是否超时或被取消。
- 点「复制筛选结果」只复制匹配的记录。分享前检查文本。日志省略命令、输出、密钥和剪贴板正文，旧版或不完整的记录只显示警告，复制时也会隐藏原文。
- 从 Beta 9 起，原生插件可在就绪时调用 `context.log("toolbox.ready")`，开始、完成或失败时分别传入 `toolbox.started`、`toolbox.completed`、`toolbox.failed`。开启详细诊断后搜索 `plugin.native.`。失败事件标为错误。仅接受完整匹配的事件名，附带参数或其他文本都会被丢弃。请勿传入用户数据。
- 从 Beta 10 起，插件运行器的权限、文件、粘贴和脚本提示会跟随工具箱语言。插件提供的标题和脚本输出请由作者自行本地化。宿主日志会过滤 `accessKey` 与 `authKey` 等字段，插件仍应避免输出任何凭据。

### 常见问题

| 现象 | 处理 |
|---|---|
| 导入失败 | 看确认页错误；JSON 用 `python3 -m json.tool` 验证 |
| 找不到 main.swift | 确认 `scripts/main.swift` 存在，`script` 路径一致 |
| 按钮执行失败 | 检查完全信任、`shell` 权限、脚本路径、工具链（如 Swift） |
| 资源读不到 | 用 `TOOLBOX_PLUGIN_DIR` / `{{plugin_dir}}` 拼接，注意包内相对路径 |
| 首页没有模块 | 检查 `modules`、模块 id 唯一、插件已启用 |
| 安装脚本没跑 | 必须导入时勾选完全信任；看设置页状态 |
| 修改宿主后打不开 | 加 `resignHost: true`，或手动 `codesign --force --deep --sign - Toolbox.app` |

---

## 11. 发布清单

- [ ] `id` 唯一、小写反向域名；
- [ ] `scripts/main.swift` 路径与动作一致；
- [ ] 资源路径全部相对包目录；
- [ ] 只声明必要权限；
- [ ] 自己在 `.toolboxplugin.zip` 里完整导入测试过；
- [ ] 没有把个人 Key / 隐私写进脚本或资源；
- [ ] 需要宿主修改时明确告知用户「完全信任」风险。
