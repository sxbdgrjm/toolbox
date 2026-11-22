# 工具箱插件协议（schemaVersion = 1）

> 一个插件就是一个 JSON 文件，后缀 `.toolboxplugin`（内容仍是 JSON）。
> 宿主只解释插件声明的**输入字段**与**动作**，不会执行插件附带的任意代码。
> 内置的六个模块（文本模板 / 快速启动 / 计算器 / 计时器 / 闹钟 / AI）是基础功能，不走插件协议。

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
    {
      "id": "copy",
      "title": "复制问候",
      "kind": "copy",
      "text": "你好，{{name}}！"
    }
  ]
}
```

把上面的内容保存为 `com.example.hello.toolboxplugin`，在「主 App → 插件 → 导入插件…」选择即可。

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
| `permissions` | [String] | 是 | 见下方权限表；动作缺少对应权限会被拒绝执行 |
| `fields` | [Field] | 是 | 输入表单，可为空数组 |
| `actions` | [Action] | 是 | 至少一个动作 |

### 权限

| 权限 | 允许的动作 |
|---|---|
| `network` | `http` |
| `clipboard` | `copy` / `paste` |
| `files` | `open_path` |
| `shell` | `shell` |

导入时设置页会显示 `permissionSummary`；`shell` 动作执行前宿主还会再弹一次系统确认框。

---

## 3. 输入字段（Field）

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `id` | String | 是 | 模板里用 `{{id}}` 引用 |
| `label` | String | 是 | 显示标签 |
| `kind` | String | 否 | `text`（默认）/ `textarea` / `number` / `secret` |
| `placeholder` | String | 否 | 输入提示 |
| `defaultValue` | String | 否 | 默认值 |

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

```json
{ "id": "open", "title": "打开官网", "kind": "open_url", "url": "https://example.com/{{path}}" }
```

必填：`url`。用系统默认浏览器打开。

### 4.2 `open_path`

```json
{ "id": "folder", "title": "打开文件夹", "kind": "open_path", "path": "~/Documents" }
```

必填：`path`。支持 `~`；需要 `files` 权限。

### 4.3 `copy`

```json
{ "id": "copy", "title": "复制", "kind": "copy", "text": "{{date}} {{name}}" }
```

必填：`text`。写入剪贴板；需要 `clipboard` 权限。

### 4.4 `paste`

```json
{ "id": "paste", "title": "插入", "kind": "paste", "text": "{{text}}" }
```

必填：`text`。走宿主的完整粘贴链路（含变量展开、辅助功能降级）；需要 `clipboard` 权限。

### 4.5 `show_text`

```json
{ "id": "preview", "title": "预览", "kind": "show_text", "text": "结果：{{value}}", "output": "markdown" }
```

必填：`text`。把结果展示在插件页输出区，不触发外部动作。

### 4.6 `http`

```json
{
  "id": "fetch",
  "title": "请求接口",
  "kind": "http",
  "url": "https://api.example.com/search?q={{query}}",
  "method": "GET",
  "headers": { "Accept": "application/json" },
  "output": "json"
}
```

| 字段 | 说明 |
|---|---|
| `url` | 必填；支持模板变量 |
| `method` | 默认 `GET` |
| `headers` | 可选字典，值支持变量 |
| `body` | 可选；设置后默认 `Content-Type: application/json` |
| `output` | `text` / `markdown` / `json`（JSON 会格式化） |

需要 `network` 权限；请求在本地直接发出，不经过工具箱服务器。

### 4.7 `shell`

```json
{ "id": "run", "title": "执行命令", "kind": "shell", "command": "echo {{text}}" }
```

必填：`command`；经 `/bin/sh -c` 执行，输出合并 stdout/stderr。需要 `shell` 权限，执行前有确认框。

> ⚠️ `shell` 权限等同于把本机命令执行交给插件作者。只导入你信任来源的插件。

---

## 5. 模板变量

动作里的字符串、headers、body、command 都支持：

| 变量 | 展开 |
|---|---|
| `{{字段id}}` | 表单里对应字段的值 |
| `{{date}}` | `yyyy-MM-dd` |
| `{{time}}` | `HH:mm` |
| `{{datetime}}` | `yyyy-MM-dd HH:mm` |
| `{{clipboard}}` | 当前剪贴板文本 |
| `{{uuid}}` | 新 UUID |

未知变量原样保留（例如 `{{unknown}}`）。

---

## 6. 分享与导入

1. 作者：写 JSON，后缀改为 `.toolboxplugin`，发给对方；
2. 用户 2：主 App → 插件 →「导入插件…」选择文件；
3. 宿主校验 `schemaVersion`、`id` 格式、权限、动作必填字段；失败会给出具体原因；
4. 成功后插件出现在首页卡片、设置页列表，可启用/停用/导出/删除；
5. 安装位置：`~/Library/Application Support/Toolbox/plugins/<id>/plugin.json`。

同名 `id` 再次导入会覆盖，旧版本备份为 `plugin.json.bak-<时间戳>`。

---

## 7. 安全边界

- 插件不能加载动态库、不能执行 Swift 代码，只能组合上述声明式动作；
- 网络请求由宿主发起，目标由插件声明；
- `shell` 动作有显式权限 + 每次确认；
- 插件文件随导出/导入原样传输，不含本机数据；**API Key 永远不会写进插件**。

---

## 8. 版本演进

- 宿主当前支持 `schemaVersion = 1`；
- 新增字段应保持向后兼容（缺省值）；
- 破坏性变更提升 `schemaVersion`，旧宿主会拒绝并提示升级。
