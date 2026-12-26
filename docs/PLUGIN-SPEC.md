# 工具箱插件协议（schemaVersion = 1）

> 一个插件就是一个 **zip 包**：根目录 `plugin.json` + `scripts/main.swift` + 任意资源。
> 宿主渲染声明式界面；脚本只在 `run_script` / `postInstall` 且完全信任时执行。
> 面向插件作者的教程见 [插件开发手册](PLUGIN-AUTHORING-GUIDE.md)；改源代码看 [开发手册](DEVELOPER-HANDBOOK.md)。

---

## 1. 最小示例

```json
{
  "schemaVersion": 1,
  "id": "com.example.hello",
  "name": "问候生成器",
  "version": "1.0.0",
  "author": "example",
  "description": "输入名字，生成一句问候并复制到剪贴板。",
  "icon": "hand.wave",
  "tint": "F59E0B",
  "permissions": ["clipboard"],
  "fields": [
    { "id": "name", "label": "名字", "kind": "text", "defaultValue": "世界" }
  ],
  "actions": [
    { "id": "copy", "title": "复制问候", "kind": "copy", "text": "你好，{{name}}！" }
  ]
}
```

---

## 2. 顶层字段

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `schemaVersion` | Int | 是 | 当前为 `1`；高于宿主支持版本会拒绝导入 |
| `id` | String | 是 | 反向域名，小写，如 `com.example.hello`；同时作为安装目录名 |
| `name` | String | 是 | 首页卡片与设置页显示名 |
| `version` | String | 是 | 例如 `1.0.0` |
| `author` | String | 否 | 作者 |
| `description` | String | 否 | 卡片与插件页说明 |
| `icon` | String | 否 | SF Symbol 名称，默认 `puzzlepiece.extension` |
| `tint` | String | 否 | 十六进制颜色（不带 `#`），默认 `8B5CF6` |
| `permissions` | [String] | 是 | 见权限表；动作缺少对应权限会被拒绝执行 |
| `fields` | [Field] | 是 | 输入表单，可为空数组 |
| `actions` | [Action] | 是 | 至少一个动作 |
| `postInstall` | String | 否 | zip 插件包内的安装脚本相对路径；需要声明 `shell` 权限，且仅在完全信任导入时执行，可修改宿主/复制资源 |
| `resignHost` | Bool | 否 | `postInstall` 修改了 `Toolbox.app` 时设为 true，脚本成功后自动重新签名 |
| `modules` | [Module] | 否 | 插件自定义首页模块/页面；见 7.3 |

### 权限

| 权限 | 允许的动作 |
|---|---|
| `network` | `http`（仅公网 http(s)；字面 IP 与 DNS 解析都会校验，但无法完全防御 DNS rebinding） |
| `clipboard` | `copy` / `paste` / `read_clipboard` |
| `files` | `open_path` / `read_file` / `write_file` / `choose_file` |
| `shell` | `shell` |
| `apps` | `open_app` |
| `notifications` | `notify` |
| `speech` | `speak` |
| `shortcuts` | `run_shortcut` |
| `native` | 加载包内 dylib（不映射普通动作；必须完全信任） |

导入时设置页会显示权限摘要并弹出确认（递归列出 id、权限、动作、将访问的域名与快捷指令名；高危权限单独标注；含变量的 URL 会提示实际域名由运行时决定）；新插件导入后默认停用；覆盖已有插件时，只有原本已启用且本次没有任何新增权限才会保留启用。`shell` 动作执行前宿主还会显示完整命令并二次确认。

---

## 3. 输入字段（Field）

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `id` | String | 是 | 模板里用 `{{id}}` 引用，插件内唯一 |
| `label` | String | 是 | 显示标签 |
| `kind` | String | 否 | `text`（默认）/ `textarea` / `number` / `secret` / `select` / `toggle` / `date` / `slider` / `color` |
| `placeholder` | String | 否 | 输入提示 |
| `defaultValue` | String | 否 | 默认值；toggle 用 `"true"` / `"false"` |
| `options` | [String] | select 必填 | 下拉选项 |

`secret` 字段的值只存 Keychain（按主页面 / 模块页面隔离，不写 `values.json`），清空输入会真正删除旧 secret，插件卸载时一并删除全部页面 secret。ad-hoc 构建本地重签后，系统可能弹一次钥匙串授权；拒绝后 secret 读取为空，需要重新输入。字段 `id` 不能使用保留字：`output` / `date` / `time` / `datetime` / `clipboard` / `uuid` / `home` / `username` / `os` / `app_version`。

---

## 4. 动作（Action）

通用字段：

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | String | 插件内唯一 |
| `title` | String | 按钮文字 |
| `kind` | String | 见下表 |
| `systemImage` | String | 可选 SF Symbol |
| `output` | String | `text` / `markdown` / `json`，影响 `http` 结果的展示 |

### 4.1 `open_url`

必填 `url`；标准模式仅允许 `http` / `https` / `mailto`；完全信任模式放开到任意 URL scheme。用系统默认浏览器打开。

```json
{ "id": "open", "title": "打开官网", "kind": "open_url", "url": "https://example.com/{{path}}" }
```

### 4.2 `open_path`

必填 `path`；支持 `~`；需要 `files` 权限。

```json
{ "id": "folder", "title": "打开文件夹", "kind": "open_path", "path": "~/Documents" }
```

### 4.3 `open_app`

必填 `bundleId`（例如 `com.apple.Safari`）；需要 `apps` 权限。

```json
{ "id": "safari", "title": "打开 Safari", "kind": "open_app", "bundleId": "com.apple.Safari" }
```

### 4.4 `copy`

必填 `text`；需要 `clipboard` 权限。

### 4.5 `paste`

必填 `text`；走宿主完整粘贴链路；需要 `clipboard` 权限。

### 4.6 `read_clipboard`

无必填字段；把当前剪贴板文本输出到结果区；需要 `clipboard` 权限。

```json
{ "id": "read", "title": "读取剪贴板", "kind": "read_clipboard" }
```

### 4.7 `show_text`

必填 `text`；只在插件页显示，不触发外部动作。

### 4.8 `http`

| 字段 | 说明 |
|---|---|
| `url` | 必填；支持模板变量 |
| `method` | 默认 `GET` |
| `headers` | 可选字典，值支持变量 |
| `body` | 可选；设置后默认 `Content-Type: application/json` |
| `output` | `text` / `markdown` / `json`（JSON 会格式化） |

需要 `network` 权限。**标准模式**仅允许公网 `http(s)`：拒绝字面本机/内网地址与内网映射域名（`*.nip.io`、`localtest.me`、`metadata.google.internal`、`*.internal`、`*.home.arpa` 等），请求前解析 DNS 并校验解析结果，禁止重定向，响应上限 5MB（超限提示「响应超过 5MB」）。**完全信任模式**允许本机/内网地址并跟随重定向。仍无法完全防御 DNS rebinding，只应导入可信插件。

### 4.9 `shell`

必填 `command`；经 `/bin/sh -c` 执行，输出合并 stdout/stderr。需要 `shell` 权限；标准模式执行前显示完整命令确认，完全信任模式跳过确认。工作目录固定为插件自己的 `output/`（没有则 home），相对路径以它为基准。用 `posix_spawn + POSIX_SPAWN_SETPGROUP` 在 exec 前建立独立进程组，不存在 fork 竞态；超时 30 秒对整组发 SIGTERM，35 秒对整组补 SIGKILL；命令正常退出后也会清理组内残留（TERM 后 0.5 秒 SIGKILL）。输出上限 1MB，超限后停止读取并标注「输出已截断」。

### 4.10 `read_file`

需要 `files` 权限。标准模式**不会按插件给的路径直接读取**：弹出系统文件选择器，由用户选择文件，超过 5MB 拒绝，`path` 仅作提示。完全信任模式按 `path` 直接读取（仍限 5MB）。

### 4.11 `write_file`

| 字段 | 说明 |
|---|---|
| `path` | 必填；支持 `~` |
| `text` | 要写入的内容，支持变量 |
| `append` | 可选 Bool，`true` 时追加而不是覆盖 |

需要 `files` 权限。标准模式**只能写相对路径**，根目录固定为插件自己的 `output/`（`~/Library/Application Support/Toolbox/plugins/<id>/output`），绝对路径或 `..` 越界会被拒绝；完全信任模式允许任意路径写入。

```json
{ "id": "save", "title": "保存记录", "kind": "write_file", "path": "inbox.md", "append": true, "text": "- [ ] {{text}}\n" }
```

### 4.12 `choose_file`

打开系统文件选择器，把选中路径输出到结果区并复制到剪贴板。

| 字段 | 说明 |
|---|---|
| `title` | 可选提示（目前显示在结果区） |
| `extensions` | 可选，限制后缀，如 `["md", "txt"]` |

需要 `files` 权限。

### 4.13 `notify`

发送系统通知，可延迟。

| 字段 | 说明 |
|---|---|
| `text` | 必填，通知正文 |
| `notifyTitle` | 可选，通知标题（默认插件名） |
| `delayMinutes` | 可选，延迟分钟数；0/缺省表示立即 |

需要 `notifications` 权限；首次使用会请求系统授权。

```json
{ "id": "remind", "title": "10 分钟后提醒", "kind": "notify", "notifyTitle": "喝水", "text": "起来活动一下", "delayMinutes": 10 }
```

### 4.14 `speak`

朗读文本；需要 `speech` 权限。

| 字段 | 说明 |
|---|---|
| `text` | 必填 |
| `rate` | 可选，0.1–1.0，默认系统语速 |

```json
{ "id": "say", "title": "朗读", "kind": "speak", "text": "{{text}}" }
```

### 4.15 `transform`

对文本做内置转换，不需要额外权限。

| 字段 | 说明 |
|---|---|
| `text` | 必填 |
| `mode` | 必填：`base64_encode` / `base64_decode` / `url_encode` / `url_decode` / `json_pretty` / `uppercase` / `lowercase` / `trim` |

```json
{ "id": "pretty", "title": "格式化 JSON", "kind": "transform", "mode": "json_pretty", "text": "{{json}}" }
```

---

### 4.16 `script`（脚本链）

对输入文本按 `ops` 顺序执行内置处理，不执行代码；每一步失败则整体失败。

| 字段 | 说明 |
|---|---|
| `input` | 输入文本，支持变量；留空时默认取上一步输出 |
| `ops` | 指令数组，至少一项；每项 `{ "op": "...", ... }` |

可用 op：

| op | 参数 | 说明 |
|---|---|---|
| `trim` / `uppercase` / `lowercase` | 无 | 去空白 / 大写 / 小写 |
| `prepend` / `append` | `value` | 前后拼接 |
| `replace` | `from`、`to` | 普通替换 |
| `regex_replace` | `from`（正则）、`to` | 正则替换 |
| `slice` | `index`、可选 `length` | 截取 |
| `split_take` | `separator`、`index` | 按分隔符取第 N 段 |
| `json_get` | `path` | 取 JSON，如 `data.items[0].title` |
| `json_pretty` | 无 | 格式化 JSON |
| `base64_encode` / `base64_decode` | 无 | Base64 |
| `url_encode` / `url_decode` | 无 | URL 编解码 |

```json
{
  "id": "upper", "title": "转大写", "kind": "script",
  "input": "{{text}}",
  "ops": [{ "op": "trim" }, { "op": "uppercase" }]
}
```

### 4.17 `sequence`（顺序执行）

`steps` 为动作数组，**严格按顺序 await 执行**（http / shell 完成后才进入下一步）；任一步失败会立即停止并保留第一个错误，不会继续执行后续步骤。每个子动作仍单独做权限检查。最多嵌套 5 层，插件总动作数最多 100 个；动作 id 在整棵动作树内必须唯一（含 steps / then / else）。

```json
{ "id": "seq", "title": "先复制再通知", "kind": "sequence",
  "steps": [
    { "id": "c", "title": "复制", "kind": "copy", "text": "{{text}}" },
    { "id": "n", "title": "通知", "kind": "notify", "text": "已复制" }
  ] }
```

### 4.18 `branch`（条件分支）

`condition` 描述判断，`then` / `else` 为空动作数组。

```json
{
  "id": "maybe", "title": "按开关决定", "kind": "branch",
  "condition": { "field": "remind", "op": "equals", "value": "true" },
  "then": [{ "id": "n", "title": "提醒", "kind": "notify", "text": "10 分钟到了", "delayMinutes": 10 }],
  "else": [{ "id": "s", "title": "提示", "kind": "show_text", "text": "未开启提醒" }]
}
```

`condition.op`：`equals` / `not_equals` / `contains` / `empty` / `not_empty`。`condition.field` 除了字段 id，也可以用 `__output__` 对上一步输出做判断。

### 4.19 `save_file`

弹保存面板写文本；字段 `filename`（默认名）、`text`。需要 `files` 权限。

### 4.20 `open_settings`

打开系统设置；可选 `pane`，例如 `Privacy_Accessibility`。

### 4.21 `run_shortcut`

运行 macOS 快捷指令；必填 `shortcut`（快捷指令名称）。

### 4.22 `run_script`（zip 包脚本，需完全信任）

在插件包内运行脚本文件。**必须同时声明 `shell` 权限并由用户开启完全信任**，否则拒绝执行。

| 字段 | 说明 |
|---|---|
| `script` | 必填；包内相对路径，如 `scripts/hello.swift` |
| `interpreter` | 可选：`sh` / `bash` / `zsh` / `python3` / `node` / `swift` / `ruby` / `osascript`，默认 `sh` |
| `arguments` | 可选字符串数组，支持模板变量 |

运行时环境变量：`TOOLBOX_PLUGIN_DIR`、`TOOLBOX_PLUGIN_OUTPUT`、`TOOLBOX_APP_BUNDLE`；工作目录为插件 `output/`；超时 120 秒、输出上限 1MB。

```json
{
  "id": "run", "title": "运行 Swift 脚本", "kind": "run_script",
  "script": "scripts/hello.swift", "interpreter": "swift",
  "arguments": ["{{name}}"]
}
```

---

## 5. 自定义布局（layout）

不写 `layout` 时宿主自动排成“字段 → 动作 → 输出”；写了 `layout` 就按你的树渲染。

```json
"layout": {
  "type": "vstack",
  "spacing": 10,
  "children": [
    { "type": "text", "text": "标题", "style": "title" },
    { "type": "grid", "columns": 2, "children": [
      { "type": "field", "field": "name" },
      { "type": "field", "field": "mode" }
    ] },
    { "type": "hstack", "children": [
      { "type": "button", "action": "preview" },
      { "type": "button", "action": "copy" }
    ] },
    { "type": "output" }
  ]
}
```

| `type` | 说明 |
|---|---|
| `vstack` / `hstack` | 纵向 / 横向容器 |
| `grid` | 网格，`columns` 指定列数 |
| `field` | 渲染字段，`field` 为字段 id |
| `button` | 渲染动作按钮，`action` 为动作 id |
| `text` | 文本，支持变量；`style`: `title` / `caption` |
| `divider` / `spacer` | 分隔线 / 弹性间距 |
| `output` | 结果输出区 |
| `image` | SF Symbol，`systemImage` |

公共可选字段：`spacing`、`padding`、`children`。布局最多嵌套 8 层；引用不存在的字段/动作会被拒绝；**所有字段都必须放进 layout**，漏写会导致导入/加载失败（没有旧格式兼容）。

---

## 6. 模板变量

动作里的字符串、headers、body、command、path 都支持：

| 变量 | 展开 |
|---|---|
| `{{字段id}}` | 表单里对应字段的值（toggle 为 `true` / `false`） |
| `{{date}}` | `yyyy-MM-dd` |
| `{{time}}` | `HH:mm` |
| `{{datetime}}` | `yyyy-MM-dd HH:mm` |
| `{{clipboard}}` | 当前剪贴板文本；**必须声明 `clipboard` 权限**，否则渲染为空 |
| `{{uuid}}` | 新 UUID |
| `{{home}}` | 用户主目录 |
| `{{username}}` | 当前用户名 |
| `{{os}}` | 系统版本 |
| `{{app_version}}` | 工具箱版本 |
| `{{output}}` | 上一步动作的输出（用于 script / show_text / 条件） |
| `{{plugin_dir}}` | zip 插件包目录（资源文件所在位置） |
| `{{plugin_output}}` | 插件 output 目录 |

未知变量原样保留（例如 `{{unknown}}`）。

---

## 7. 分享与导入

1. 作者：把 `plugin.json`、`scripts/main.swift` 和资源打成 zip，发给对方；
2. 用户 2：主 App → 插件 →「导入插件包…」选择 zip；
3. 宿主严格校验 schemaVersion、包路径、id 格式、字段/动作 id 唯一、权限、动作必填字段、layout 字段覆盖；
4. 成功后出现在首页卡片、设置页列表，可启用/停用/导出/删除；
5. 安装位置：`~/Library/Application Support/Toolbox/plugins/<id>/`，目录名必须等于 `manifest.id`，否则会作为加载失败处理；
6. zip ≤ 50MB（解压 100MB / 2000 文件）；新导入的插件**默认停用**，需在设置页手动开启；**没有旧格式兼容**，加载与导入都走同一套严格校验。

同名 `id` 再次导入会覆盖，旧版本备份为 `plugin.json.bak-<时间戳>`。若新版本新增了任何权限（不再只限 `shell` / `files` / `network` / `shortcuts`），会强制停用，需要用户重新确认。导入确认页会递归列出嵌套动作里的域名与快捷指令。

---

## 7.1 输出限制

输出区最多显示前 200KB；Markdown 模式最多显示前 50KB。复制按钮始终复制完整内容。

## 7.2 zip 插件包（唯一格式）

插件包后缀 `.toolboxplugin.zip` / `.zip`：

```
my-plugin.zip
├── plugin.json
├── scripts/main.swift      # 约定主程序，任意脚本/资源也可
├── resources/notes.txt
├── scripts/install.sh      # 可选，postInstall
└── native/Plugin.dylib     # 可选，原生 Swift 插件
```

- `plugin.json` 必须在包根目录（或只有一个顶层目录时放在该目录内）；
- 通过 Toolbox 升级包分发插件时，插件包不得带 `postInstall`；升级包内插件更新保留信任仅在权限未增加时成立；详见 [UPGRADE-PACKAGE.md](UPGRADE-PACKAGE.md)；
- 任意文件类型都会原样解压到插件目录，可用 `{{plugin_dir}}` 访问；
- 限制：zip ≤ 50MB、解压后 ≤ 100MB、文件数 ≤ 2000；拒绝 `..`、绝对路径、符号链接；
- 包内 `postInstall` 指向的脚本只有在**导入时勾选完全信任**才会执行，需要声明 `shell` 权限；按扩展名选择解释器（`.py`→python3、`.js`→node、`.swift`→swift、`.rb`→ruby，其他按 sh），可用于编译 Swift、复制资源或修改宿主文件；
- 修改 `Toolbox.app` 会破坏 ad-hoc 签名；设置 `resignHost: true` 可在安装脚本成功后自动重新签名。

## 7.3 插件自定义模块（modules）

插件除了自己的主页面，还能向工具箱首页增加**自定义模块卡片**。每个模块有自己的字段、动作和布局：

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

- `modules` 为可选数组；每个模块的 `id` 在插件内唯一，字符范围 `a-z0-9_-`；
- 模块复用 manifest 的 `permissions` / 信任状态；
- 每个模块的字段、动作、布局按主页面同样的规则校验；
- 首页会多出对应卡片；点开后使用模块自己的输入、按钮和结果区；
- 模块页的字段值单独存 `values-<module-id>.json`，不会和主页面互相覆盖；
- 模块页仍可访问 `plugin.json` 所在目录与 `output/`。

## 7.4 原生 Swift 插件（`native`）

需要真正的 SwiftUI / AppKit 自定义界面时，插件可以携带预编译 dylib：

```json
"permissions": ["native"],
"fields": [],
"actions": [],
"native": {
  "dylib": "native/MyPlugin.dylib",
  "entryClass": "MyPlugin",
  "apiVersion": 1,
  "modules": [
    { "id": "clock", "title": "Clock", "icon": "clock.fill", "tint": "0EA5E9" }
  ]
}
```

- `native` 存在时 `actions` 可以为空（没有声明式页面）；
- `dylib` 必须是包内相对路径；`entryClass` 必须是全局唯一的 `@objc(ClassName)` NSObject 类，建议带插件前缀（同名类会被拒绝）；
- 宿主在用户**完全信任**后 `dlopen`，调用 `makeViewController(moduleID:context:)`；
- native 模块会作为首页卡片出现，点击后直接渲染 `NSViewController`；
- SDK 文件：[docs/plugin-sdk/ToolboxPluginSDK.swift](plugin-sdk/ToolboxPluginSDK.swift)；
- 原生插件与宿主同进程运行，拥有进程权限，可能崩溃面板（崩溃会导致面板/Agent 退出）；只加载可信 dylib；当前仅支持 arm64；
- 原生插件更新后设置页会提示重启，重启会同时结束设置 App 与 Agent。

编译示例：

```bash
swiftc -emit-library -o native/MyPlugin.dylib \
  scripts/main.swift docs/plugin-sdk/ToolboxPluginSDK.swift \
  -framework AppKit -framework SwiftUI
```

## 8. 安全边界

- `network` 权限的语义是「可访问公网域名」，不是「绝对禁止内网」；
- `secret` 字段只存 Keychain，卸载时删除；
- 加载失败的插件目录可在设置页直接删除；

- 标准声明式插件不能加载动态库、不能执行 Swift 代码，只能组合声明式动作；**完全信任后的原生插件（预编译 dylib）与 `run_script` 是明确例外**；
- 网络请求由宿主发起，目标由插件声明；
- `shell` 有显式权限 + 每次确认；`write_file` / `read_file` 只能访问用户有权限的路径；
- 通知、朗读、打开应用都需要对应权限声明；
- 插件包默认导出排除 `values.json`、`values-*.json`、`output/` 等本机数据（显式勾选包含用户数据时除外）；**API Key 永远不会写进插件**。

---

## 9. 完全信任模式（用户本地授权）

完全信任**不是 manifest 字段**，而是用户在导入或设置页给单个插件的本地授权：

| 能力 | 标准模式 | 完全信任模式 |
|---|---|---|
| `read_file` | 弹选择器，用户选文件 | 按 `path` 直接读（5MB 上限） |
| `write_file` | 仅插件 `output/` 相对路径 | 任意路径写入（相对路径仍锚定 `output/`；绝对路径/`~` 放开，自动建父目录） |
| `http` | 仅公网、禁重定向 | 允许本机/内网、跟随重定向（5MB 上限） |
| `shell` | 每次执行前确认 | 不逐次确认 |
| `open_url` | 仅 http/https/mailto | 任意 URL scheme |

- 导入插件时勾选「完全信任」；设置页插件行可随时开启/撤销；
- 重新导入同一插件会**清除信任**，必须重新授权；卸载也会清除；
- 信任状态只存本机，不随插件文件导出；
- 相对路径始终以插件 `output/` 为基准；要用任意路径请写绝对路径或 `~/...`；
- 只对你自己编写或完全信任作者的插件开启。

## 10. 版本演进

- 宿主当前支持 `schemaVersion = 1`；
- 新增字段应保持向后兼容（缺省值）；
- 破坏性变更提升 `schemaVersion`，旧宿主会拒绝并提示升级。
