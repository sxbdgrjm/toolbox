# 插件作者指南

> **这份文档给“做插件的人”看**，不需要懂 Swift、不需要改工具箱源代码。
> 你只需要写一个 JSON 文件，导入工具箱，就能得到一张模块卡片；把它发给别人，对方导入即可使用。
>
> 如果你想改工具箱本身的源代码，请看 [开发手册](DEVELOPER-HANDBOOK.md)。
> 完整字段参考：[插件协议 v1](PLUGIN-SPEC.md)。
>
> 本文是 Markdown 版；直接转发给插件作者可用 [Word 版](PLUGIN-AUTHORING-GUIDE.docx)（排版好、含截图）。

---

## 0. 先看三句话

你可能想问：我不会编程，也能写插件吗？能。

- 插件就是一个普通文本文件，里面写几行“名称、按钮、按钮做什么”。
- 最快的做法不是从空白写，而是复制一个现成插件，改几个字。
- 分享就是把这一个文件发给对方，对方导入就能用。

## 1. 插件是什么

- 一个后缀为 `.toolboxplugin` 的 **JSON 文件**；
- 里面声明：名称、图标、输入字段、按钮动作；
- 工具箱负责渲染界面、执行动作，**不会运行你写的任意代码**；
- 内置的文本模板 / 快速启动 / 计算器 / 计时器 / 闹钟 / AI 是基础功能，不属于插件。

![插件卡片](../docs/assets/preview-plugin-home.png)

---

### JSON 只要记住 5 条

- 只用英文双引号 `"`，不能用中文引号“”；
- 每一项后面用英文逗号 `,`，但最后一项后面不要加逗号；
- 大括号 `{ }` 和中括号 `[ ]` 必须成对；
- 冒号 `:` 左边是名字，右边是内容；
- JSON 里不能写注释，也不能有多余的文字。

错误写法（中文引号 + 最后一项多逗号）：

```json
{
  “name”: “我的插件”,
  “actions”: [ ],
}
```

正确写法：

```json
{
  "name": "我的插件",
  "actions": [ ]
}
```

注意：上面只是语法示例，真正能用的插件还需要 id、version、permissions 等字段，请用第 2 步的完整模板。

## 2. 五分钟写第一个插件

### 第 1 步：新建一个文本文件

用 VS Code、Sublime、甚至「文本编辑」都可以（记得保存为纯文本）。

粘贴下面内容：

```json
{
  "schemaVersion": 1,
  "id": "com.yourname.hello",
  "name": "问候卡片",
  "version": "1.0.0",
  "author": "你的名字",
  "description": "输入名字，生成问候语。",
  "icon": "hand.wave",
  "tint": "F59E0B",
  "permissions": ["clipboard"],
  "fields": [
    {
      "id": "name",
      "label": "名字",
      "kind": "text",
      "placeholder": "输入名字",
      "defaultValue": "世界"
    }
  ],
  "actions": [
    {
      "id": "preview",
      "title": "预览问候",
      "kind": "show_text",
      "text": "你好，{{name}}！今天是 {{date}}。"
    },
    {
      "id": "copy",
      "title": "复制问候",
      "kind": "copy",
      "text": "你好，{{name}}！"
    }
  ]
}
```

### 第 2 步：保存成 `.toolboxplugin`

把文件名改成：

```
com.yourname.hello.toolboxplugin
```

> 例如 `com.yourname.hello.toolboxplugin`，内容仍然是 JSON。
> `id` 必须是小写反向域名，并且和文件名无关，但建议一致。

### 第 3 步：导入

打开 **工具箱设置 → 插件 → 导入插件…**，选中文件。

成功后：

- 首页多出一张「问候卡片」；
- 设置页插件列表出现它，可启用 / 停用 / 导出 / 删除；
- 点卡片进入插件页，填名字、点「预览问候」。

### 第 4 步：分享

把 `.toolboxplugin` 文件直接发给别人；对方同样导入即可。

---

### 2.5 看不懂代码？先改一个现成的

这是最容易成功的方式：不要从空白开始，直接改示例。

1. 在工具箱文件夹里找到 `docs/plugins/com.example.hello.toolboxplugin`，复制到桌面；
2. 右键 →「打开方式」→「文本编辑」。如果显示成一整段，点菜单「格式 → 制作纯文本」；
3. 只改引号里的中文：`name`（插件名）、`description`（说明）、`text`（按钮生成的内容）；
4. 文件 → 存储；文件名改成 `你的名字.toolboxplugin`，弹窗里点「使用 .toolboxplugin」；
5. 按第 3 步导入，测试卡片、预览、复制三个动作。

改哪几个字：

| 位置 | 改成什么 |
|---|---|
| `name` | 插件显示名，例如「今日待办」 |
| `description` | 一句话说明，例如「复制今天的待办模板」 |
| `text` | 按钮生成的内容，例如「{{date}} 待办：」 |
| `id` | 建议改成 `com.你的拼音.插件名`，全小写、用点分隔 |

其他字段（version、permissions、actions 结构）先不要动；改坏了就重新复制一份示例。

## 3. 插件由哪几部分组成

| 部分 | 作用 |
|---|---|
| `id` / `name` / `version` | 唯一标识、显示名、版本号 |
| `icon` / `tint` | SF Symbol 图标名 + 十六进制颜色 |
| `permissions` | 声明要用的能力（网络/剪贴板/文件/Shell） |
| `fields` | 用户能填的输入框 |
| `actions` | 用户可以点的按钮，每个动作干一件事 |

### 字段类型

| `kind` | 效果 |
|---|---|
| `text` | 单行输入（默认） |
| `textarea` | 多行输入 |
| `number` | 数字输入 |
| `secret` | 密码样式的输入（内容不显示，值存 Keychain，不写 values.json） |
| `select` | 下拉选择，需要 `options: ["A", "B"]` |
| `toggle` | 开关，值为 `"true"` / `"false"`，适合“是否追加”“是否通知” |
| `date` | 日期选择，值 `yyyy-MM-dd` |
| `slider` | 0–100 滑块 |
| `color` | 颜色选择，值 6 位十六进制 |

字段里的 `id` 就是模板变量名：`{{name}}`、`{{city}}`。不要用保留字（output / date / time / datetime / clipboard / uuid / home / username / os / app_version），导入时会报错。

### 常用动作

| `kind` | 做什么 | 必填 | 权限 |
|---|---|---|---|
| `open_url` | 用浏览器打开链接 | `url` | 无 |
| `open_path` | 打开文件/文件夹 | `path` | `files` |
| `open_app` | 打开应用 | `bundleId`，如 `com.apple.Safari` | `apps` |
| `copy` | 复制文本到剪贴板 | `text` | `clipboard` |
| `paste` | 粘贴到当前输入框 | `text` | `clipboard` |
| `read_clipboard` | 读取当前剪贴板 | 无 | `clipboard` |
| `show_text` | 在插件页显示结果 | `text` | 无 |
| `http` | 发一个 HTTP 请求，显示响应 | `url`，可选 `method/headers/body/output` | `network` |
| `transform` | 文本转换（base64 / url / JSON 美化 / 大小写） | `text` + `mode` | 无 |

### 更多动作（进阶）

| `kind` | 做什么 | 必填 | 权限 |
|---|---|---|---|
| `read_file` | 让用户选文件并显示 | 无（会弹选择器） | `files` |
| `write_file` | 写入插件自己的 output/ | `path`（相对路径），可选 `text`、`append` | `files` |
| `choose_file` | 打开文件选择器，输出路径 | 无，可选 `extensions` | `files` |
| `notify` | 发系统通知，可延迟 | `text`，可选 `notifyTitle`、`delayMinutes` | `notifications` |
| `speak` | 朗读文本 | `text`，可选 `rate` | `speech` |
| `save_file` | 弹保存面板写文本 | 可选 `filename`、`text` | `files` |
| `script` | 文本脚本链（trim/替换/JSON 提取/Base64…） | `input` + `ops` | 无 |
| `sequence` | 顺序执行一串动作 | `steps` | 子动作各自权限 |
| `branch` | 按字段条件走 then / else | `condition` + `then` / `else` | 子动作各自权限 |
| `open_settings` | 打开系统设置 | 可选 `pane` | 无 |
| `run_shortcut` | 运行快捷指令 | `shortcut` | 无 |
| `shell` | 执行本机命令（30s 超时 / 1MB 输出上限） | `command` | `shell`（每次确认） |
| `run_script` | 运行插件包内脚本（Swift/Python/Shell 等） | `script`，可选 `interpreter`、`arguments` | `shell` + 完全信任 |

### 自由布局（可选）

默认宿主会把字段和动作排成竖排；如果想自己排版，加一个顶层 `layout`：

```json
"layout": {
  "type": "vstack",
  "spacing": 10,
  "children": [
    { "type": "text", "text": "标题", "style": "title" },
    { "type": "grid", "columns": 2, "children": [
      { "type": "field", "field": "text" },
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

容器：`vstack` / `hstack` / `grid`（`columns`）；叶子：`field`、`button`、`text`、`divider`、`spacer`、`output`、`image`。最多嵌套 8 层，引用不存在的字段/动作会导入失败；**新导入时所有字段都必须放进去**，漏写字段会导入失败（旧插件加载会放宽，并在运行器里补出漏掉的字段）。

### 脚本与流程

`script` 对文本做内置处理（不执行代码）：

```json
{
  "id": "upper", "title": "转大写", "kind": "script",
  "input": "{{text}}",
  "ops": [{ "op": "trim" }, { "op": "uppercase" }]
}
```

可用 op：`trim`、`uppercase`、`lowercase`、`replace`、`regex_replace`、`slice`、`split_take`、`json_get`、`json_pretty`、`base64_encode/decode`、`url_encode/decode`。

`script` 的 `input` 留空时会自动接上一步的输出；任意字符串里也可以用 `{{output}}` 引用上一步结果。`sequence` 会等 http / shell 完成后才执行下一步；任一步失败会停止，不会继续跑后面的动作。

`sequence` / `branch` 可以组合多个动作：

```json
{
  "id": "seq", "title": "先复制再通知", "kind": "sequence",
  "steps": [
    { "id": "c", "title": "复制", "kind": "copy", "text": "{{text}}" },
    { "id": "n", "title": "通知", "kind": "notify", "text": "已复制" }
  ]
}
```

完整语法见 [插件协议](PLUGIN-SPEC.md)。

### 模板变量

动作里的字符串都可以用：

| 写法 | 结果 |
|---|---|
| `{{字段id}}` | 用户填的内容 |
| `{{date}}` | `2026-11-22` |
| `{{time}}` | `14:30` |
| `{{datetime}}` | 日期 + 时间 |
| `{{clipboard}}` | 当前剪贴板文字（需声明 `clipboard` 权限，否则为空） |
| `{{uuid}}` | 新 UUID |
| `{{home}}` | 用户主目录 |
| `{{username}}` | 当前用户名 |
| `{{os}}` | 系统版本（属于本机信息，导入时提示） |
| `{{app_version}}` | 工具箱版本 |
| `{{plugin_dir}}` | zip 插件包目录（资源文件） |
| `{{plugin_output}}` | 插件 output 目录 |

没写对的变量会原样保留，例如 `{{unknown}}`。

---

## 4. 常见插件例子

仓库 `docs/plugins/` 里还有可直接导入的实用示例：JSON 格式化、工作网址、稍后提醒、记一条、翻译，以及自由布局 / 多动作 / 脚本链演示。

### 4.1 打开带搜索词的网页

```json
{
  "id": "search",
  "title": "搜索",
  "kind": "open_url",
  "url": "https://www.google.com/search?q={{query}}"
}
```

### 4.2 请求接口并格式化 JSON

```json
{
  "id": "weather",
  "title": "查询天气",
  "kind": "http",
  "url": "https://api.example.com/weather?city={{city}}",
  "method": "GET",
  "headers": { "Accept": "application/json" },
  "output": "json"
}
```

### 4.3 复制一段带日期的话

```json
{
  "id": "note",
  "title": "复制今日记录",
  "kind": "copy",
  "text": "{{date}}：{{content}}"
}
```

### 4.4 执行命令（谨慎）

```json
{
  "id": "shell",
  "title": "查看磁盘占用",
  "kind": "shell",
  "command": "df -h"
}
```

> `shell` 等同于让插件执行本机命令。只给你信任的插件声明这个权限。

### 4.5 读取剪贴板并转换

```json
{
  "id": "toUpper",
  "title": "转大写",
  "kind": "transform",
  "mode": "uppercase",
  "text": "{{clipboard}}"
}
```

### 4.6 延迟提醒

```json
{
  "id": "remind",
  "title": "10 分钟后提醒",
  "kind": "notify",
  "notifyTitle": "喝水",
  "text": "起来活动一下",
  "delayMinutes": 10
}
```

### 4.7 追加到笔记文件

```json
{
  "id": "append",
  "title": "记一条",
  "kind": "write_file",
  "path": "~/Notes/inbox.md",
  "append": true,
  "text": "- [ ] {{text}}\n"
}
```

---

## 5. 导入、升级、分享

### 导入

设置 → 插件 →「导入插件…」→ 选择 `.toolboxplugin`，或选择 `.zip` / `.toolboxplugin.zip` 插件包。

导入前会弹出确认（id、权限、动作、将访问的域名 / 快捷指令）；校验不通过会提示原因。新插件导入后默认停用，需要在列表里手动开启。

### 升级

- 保持 `id` 不变，改 `version`；
- 重新导入会覆盖旧版本，旧文件自动备份为 `plugin.json.bak-<时间戳>`；
- **如果新版本新增了 shell / files / network / shortcuts 权限，会被强制停用**，对方需要在列表里重新开启；
- 别人的旧版本不会被静默更新，需要你重新发文件。

### zip 插件包（进阶）

如果插件需要附带 Swift 脚本、Python 脚本、图片、模板等任意文件，可以打成一个 zip 包：

```
my-plugin.zip
├── plugin.json          # 必须在根目录
├── scripts/hello.swift
├── resources/notes.txt
└── install.sh           # 可选，postInstall
```

`plugin.json` 里声明安装脚本和脚本动作：

```json
{
  "postInstall": "install.sh",
  "permissions": ["shell"],
  "actions": [
    {
      "id": "run", "title": "运行", "kind": "run_script",
      "script": "scripts/hello.swift", "interpreter": "swift",
      "arguments": ["{{name}}"]
    }
  ]
}
```

- 包内文件都会解压到插件目录，可用 `{{plugin_dir}}` 访问；
- `run_script` 支持 `sh/bash/zsh/python3/node/swift/ruby/osascript`，需要 `shell` 权限并且用户开启完全信任；超时 120 秒、输出上限 1MB；
- `postInstall` 只在导入时勾选完全信任才执行，且需要在 `permissions` 里声明 `shell`；按扩展名选择解释器（`.py`/`.js`/`.swift`/`.rb`，其他按 sh），可编译 Swift、复制资源或修改宿主；
- 限制：zip ≤50MB、解压 ≤100MB、≤2000 文件，不允许 `..`、绝对路径、符号链接；
- 修改 `Toolbox.app` 时在 `plugin.json` 里加 `"resignHost": true`，脚本成功后工具箱会自动重新签名；不加则不签，避免仅跑脚本也改签名。

### 分享

- 只发 `.toolboxplugin` 或 zip 插件包；
- 不要包含你的 API Key、账号、本机路径等隐私信息——插件文件本身不会自动带这些，但别手写进去；
- 对方需要工具箱 **v0.4 或更高**。

---

## 6. 权限与安全

| 权限 | 意味着 |
|---|---|
| `network` | 发起公网 http(s) 请求（宿主会拦本机/内网与常见映射域名，但不能完全防 DNS rebinding） |
| `clipboard` | 读写剪贴板 |
| `files` | 打开/读取/写入本机文件 |
| `apps` | 打开其他应用 |
| `notifications` | 发系统通知（首次会请求授权） |
| `speech` | 朗读文字 |
| `shortcuts` | 运行快捷指令 |
| `shell` | 执行本机命令（每次弹确认） |

- 插件不能加载动态库、不能执行 Swift 代码；
- 工具箱不会把 API Key 交给插件；
- 导入陌生插件前，先看 `permissions` 和 `actions`；
- `shell` 权限风险最高，非必要不要用。

### 完全信任模式（用户决定）

普通模式会限制：`read_file` 必须让用户选文件、`write_file` 只能写插件自己的 `output/`、`http` 只能访问公网、`shell` 每次确认。

如果你的插件确实需要**任意路径文件、本机/内网接口、无确认的 shell**，用户可以在导入或设置页勾选「完全信任」。注意：

- 信任是**用户本地授权**，不是 manifest 字段，插件不能自行开启；
- 重新导入会清除信任，用户必须重新授权；
- 不要默认假设用户会信任；在插件说明里写清为什么需要；
- 信任模式下相对路径仍以插件 `output/` 为基准；任意路径请写绝对路径或 `~/...`；
- 信任模式仍然有 5MB 文件/HTTP 上限和 1MB shell 输出上限。

---

## 7. 排错

| 现象 | 原因/解决 |
|---|---|
| 导入失败：schemaVersion 过高 | 用当前版本工具箱支持的 `schemaVersion: 1` |
| 导入失败：id 不合法 | 必须是小写反向域名，如 `com.name.plugin` |
| 导入失败：缺少权限 | 动作需要 `network/clipboard/files/shell`，在 `permissions` 补上 |
| 点动作没反应 | 看插件页底部错误提示；确认字段 id 与 `{{变量}}` 一致 |
| 网络请求失败 | 检查 URL 是否可访问；https 证书；接口是否需要 header |
| 图标不显示 | `icon` 用 SF Symbol 名称，例如 `hand.wave`、`globe`、`terminal` |
| 颜色不对 | `tint` 是 6 位十六进制，不带 `#`，例如 `0EA5E9` |
| 卡片没出现 | 设置页插件开关是否启用；首页是否需要滚动 |

---

## 8. 发布清单

- [ ] `id` 唯一、反向域名、保持稳定；
- [ ] `name` / `description` / `version` 填好；
- [ ] `permissions` 只声明真正需要的；
- [ ] 每个动作的必填字段齐全；
- [ ] 自己导入测试过（预览、复制、联网等）；
- [ ] 没有把个人 Key / 隐私写进 JSON；
- [ ] 附一句使用说明发给对方。

---

## 9. 常见问题

**Q：插件会不会弄坏我的电脑？**
A：插件不能运行任意代码，只能组合声明式动作。唯一有风险的是 `shell`（执行本机命令），需要作者声明 `shell` 权限，且每次执行都会弹确认框。

**Q：不联网能用吗？**
A：能。只有 `http` 动作需要网络权限；复制、打开文件、显示文字都不需要联网。

**Q：能改图标和颜色吗？**
A：能。`icon` 用 SF Symbols 的图标名，`tint` 用 6 位十六进制颜色，例如 `F59E0B`。

**Q：别人能改我的插件吗？**
A：能。插件是明文 JSON；如果不希望被改，约定署名或只发给信任的人。

**Q：导入后首页没看到？**
A：先看设置页插件开关是否启用；首页卡片多时需要滚动；确认导入时提示成功。

**Q：能让工具箱多出全新界面吗？**
A：不能。插件只能使用现有字段和动作；需要新控件要找工具箱作者扩展协议。

**Q：需要给插件签名或公证吗？**
A：不需要。插件只是数据文件，工具箱导入时做格式和权限校验。

## 10. 进阶

- 需要更多字段类型、动作类型（例如上传文件、定时任务）时，向工具箱提交 issue，或在源代码里扩展 `PluginManifest` 与 `PluginRunnerView`；
- 想改工具箱本身：看 [开发手册](DEVELOPER-HANDBOOK.md)；
- 完整协议字段、错误码、版本策略：[插件协议 v1](PLUGIN-SPEC.md)。
