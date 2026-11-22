# 工具箱插件协议（schemaVersion = 1）

> 一个插件就是一个 JSON 文件，后缀 `.toolboxplugin`（内容仍是 JSON）。
> 宿主只解释插件声明的**输入字段**与**动作**，不会执行插件附带的任意代码。
> 面向插件作者的教程见 [插件作者指南](PLUGIN-AUTHORING-GUIDE.md)；改源代码看 [开发手册](DEVELOPER-HANDBOOK.md)。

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

### 权限

| 权限 | 允许的动作 |
|---|---|
| `network` | `http` |
| `clipboard` | `copy` / `paste` / `read_clipboard` |
| `files` | `open_path` / `read_file` / `write_file` / `choose_file` |
| `shell` | `shell` |
| `apps` | `open_app` |
| `notifications` | `notify` |
| `speech` | `speak` |

导入时设置页会显示权限摘要；`shell` 动作执行前宿主还会再弹一次系统确认框。

---

## 3. 输入字段（Field）

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `id` | String | 是 | 模板里用 `{{id}}` 引用，插件内唯一 |
| `label` | String | 是 | 显示标签 |
| `kind` | String | 否 | `text`（默认）/ `textarea` / `number` / `secret` / `select` / `toggle` |
| `placeholder` | String | 否 | 输入提示 |
| `defaultValue` | String | 否 | 默认值；toggle 用 `"true"` / `"false"` |
| `options` | [String] | select 必填 | 下拉选项 |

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

必填 `url`；用系统默认浏览器打开。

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

需要 `network` 权限。

### 4.9 `shell`

必填 `command`；经 `/bin/sh -c` 执行，输出合并 stdout/stderr。需要 `shell` 权限，执行前有确认框。

### 4.10 `read_file`

必填 `path`；读取 UTF-8 文本并输出；需要 `files` 权限。

```json
{ "id": "read", "title": "读取文件", "kind": "read_file", "path": "~/.zshrc" }
```

### 4.11 `write_file`

| 字段 | 说明 |
|---|---|
| `path` | 必填；支持 `~` |
| `text` | 要写入的内容，支持变量 |
| `append` | 可选 Bool，`true` 时追加而不是覆盖 |

需要 `files` 权限。

```json
{ "id": "save", "title": "保存记录", "kind": "write_file", "path": "~/Notes/inbox.md", "append": true, "text": "- [ ] {{text}}\n" }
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

## 5. 模板变量

动作里的字符串、headers、body、command、path 都支持：

| 变量 | 展开 |
|---|---|
| `{{字段id}}` | 表单里对应字段的值（toggle 为 `true` / `false`） |
| `{{date}}` | `yyyy-MM-dd` |
| `{{time}}` | `HH:mm` |
| `{{datetime}}` | `yyyy-MM-dd HH:mm` |
| `{{clipboard}}` | 当前剪贴板文本 |
| `{{uuid}}` | 新 UUID |
| `{{home}}` | 用户主目录 |
| `{{username}}` | 当前用户名 |
| `{{os}}` | 系统版本 |
| `{{app_version}}` | 工具箱版本 |

未知变量原样保留（例如 `{{unknown}}`）。

---

## 6. 分享与导入

1. 作者：写 JSON，后缀改为 `.toolboxplugin`，发给对方；
2. 用户 2：主 App → 插件 →「导入插件…」选择文件；
3. 宿主校验 schemaVersion、id 格式、字段/动作 id 唯一、权限、动作必填字段；
4. 成功后出现在首页卡片、设置页列表，可启用/停用/导出/删除；
5. 安装位置：`~/Library/Application Support/Toolbox/plugins/<id>/plugin.json`。

同名 `id` 再次导入会覆盖，旧版本备份为 `plugin.json.bak-<时间戳>`。

---

## 7. 安全边界

- 插件不能加载动态库、不能执行 Swift 代码，只能组合声明式动作；
- 网络请求由宿主发起，目标由插件声明；
- `shell` 有显式权限 + 每次确认；`write_file` / `read_file` 只能访问用户有权限的路径；
- 通知、朗读、打开应用都需要对应权限声明；
- 插件文件随导出/导入原样传输，不含本机数据；**API Key 永远不会写进插件**。

---

## 8. 版本演进

- 宿主当前支持 `schemaVersion = 1`；
- 新增字段应保持向后兼容（缺省值）；
- 破坏性变更提升 `schemaVersion`，旧宿主会拒绝并提示升级。
