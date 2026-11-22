# 插件作者指南

> **这份文档给“做插件的人”看**，不需要懂 Swift、不需要改工具箱源代码。
> 你只需要写一个 JSON 文件，导入工具箱，就能得到一张模块卡片；把它发给别人，对方导入即可使用。
>
> 如果你想改工具箱本身的源代码，请看 [开发手册](DEVELOPER-HANDBOOK.md)。
> 完整字段参考：[插件协议 v1](PLUGIN-SPEC.md)。

---

## 1. 插件是什么

- 一个后缀为 `.toolboxplugin` 的 **JSON 文件**；
- 里面声明：名称、图标、输入字段、按钮动作；
- 工具箱负责渲染界面、执行动作，**不会运行你写的任意代码**；
- 内置的文本模板 / 快速启动 / 计算器 / 计时器 / 闹钟 / AI 是基础功能，不属于插件。

![插件卡片](../docs/assets/preview-plugin-home.png)

---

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
| `secret` | 密码样式的输入（内容不显示） |

字段里的 `id` 就是模板变量名：`{{name}}`、`{{city}}`。

### 七种动作

| `kind` | 做什么 | 必填 | 权限 |
|---|---|---|---|
| `open_url` | 用浏览器打开链接 | `url` | 无 |
| `open_path` | 打开文件/文件夹 | `path` | `files` |
| `copy` | 复制文本到剪贴板 | `text` | `clipboard` |
| `paste` | 粘贴到当前输入框 | `text` | `clipboard` |
| `show_text` | 在插件页显示结果 | `text` | 无 |
| `http` | 发一个 HTTP 请求，显示响应 | `url`，可选 `method/headers/body/output` | `network` |
| `shell` | 执行本机命令 | `command` | `shell`（每次确认） |

### 模板变量

动作里的字符串都可以用：

| 写法 | 结果 |
|---|---|
| `{{字段id}}` | 用户填的内容 |
| `{{date}}` | `2026-11-22` |
| `{{time}}` | `14:30` |
| `{{datetime}}` | 日期 + 时间 |
| `{{clipboard}}` | 当前剪贴板文字 |
| `{{uuid}}` | 新 UUID |

没写对的变量会原样保留，例如 `{{unknown}}`。

---

## 4. 常见插件例子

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

---

## 5. 导入、升级、分享

### 导入

设置 → 插件 →「导入插件…」→ 选择 `.toolboxplugin`。

校验不通过会直接提示原因（缺少权限、动作缺字段、id 不合法等）。

### 升级

- 保持 `id` 不变，改 `version`；
- 重新导入会覆盖旧版本，旧文件自动备份为 `plugin.json.bak-<时间戳>`；
- 别人的旧版本不会被静默更新，需要你重新发文件。

### 分享

- 只发 `.toolboxplugin` 文件；
- 不要包含你的 API Key、账号、本机路径等隐私信息——插件文件本身不会自动带这些，但别手写进去；
- 对方需要工具箱 **v0.4 或更高**。

---

## 6. 权限与安全

| 权限 | 意味着 |
|---|---|
| `network` | 插件可以让工具箱发起网络请求 |
| `clipboard` | 读写剪贴板 |
| `files` | 打开本机文件/文件夹 |
| `shell` | 执行本机命令（每次弹确认） |

- 插件不能加载动态库、不能执行 Swift 代码；
- 工具箱不会把 API Key 交给插件；
- 导入陌生插件前，先看 `permissions` 和 `actions`；
- `shell` 权限风险最高，非必要不要用。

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

## 9. 进阶

- 需要更多字段类型、动作类型（例如上传文件、定时任务）时，向工具箱提交 issue，或在源代码里扩展 `PluginManifest` 与 `PluginRunnerView`；
- 想改工具箱本身：看 [开发手册](DEVELOPER-HANDBOOK.md)；
- 完整协议字段、错误码、版本策略：[插件协议 v1](PLUGIN-SPEC.md)。
