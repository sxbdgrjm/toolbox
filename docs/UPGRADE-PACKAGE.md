# Toolbox 升级包规范

适用版本：v4.0.0 及以上。升级包后缀 `.toolboxupdate.zip` / `.zip`，与插件包使用同一个导入入口，导入时根据包内是否存在 `update.json` 自动区分。

## 1. 版本规则

- 正式版使用 `MAJOR.MINOR.PATCH` 三段式版本，Beta 测试版使用 `MAJOR.MINOR.PATCH-beta.XX`（`XX` 为 `01`–`99` 两位数字，例如 `4.2.0-beta.01`）；
- 同一核心版本：`x.y.z-beta.01 < x.y.z-beta.02 < ... < x.y.z`（正式版高于同核心 Beta）；只接受合法格式，`-beta.1`、`-beta.00`、`-beta.100`、`-rc.01` 等会被拒绝；
- 升级包 manifest 的 `version` 与 `minVersion` 都支持上述两种格式，实际版本字符串会写入主 App 的 `CFBundleShortVersionString` / `CFBundleVersion`；
- 只能安装比当前版本更新的包；相同版本或降级会被拒绝；
- 同一 major 内的更新（例如 4.0.1、4.1.0）可回滚，只保留最近一次回滚点；
- 跨 major 更新（例如 4.x → 5.0.0）视为大更新，应用后清除回滚点，永久不可回滚；
- 回滚本身也会消耗回滚点，不能连续回滚到更早版本。

## 2. 包结构

```text
Toolbox-4.0.1.toolboxupdate.zip
├── update.json
├── payload/
│   └── Contents/Resources/...     # 核心 App 文件（target 必须位于 Contents/ 内）
└── plugins/
    └── com.example.foo.toolboxplugin.zip  # 可选：随升级安装/更新的插件
```

`update.json`：

```json
{
  "format": "toolbox-update",
  "formatVersion": 1,
  "version": "4.0.1",
  "build": 401,
  "name": "Toolbox 4.0.1",
  "notes": "修复若干问题",
  "createdAt": "2026-12-18T12:00:00Z",
  "minVersion": "4.0.0",
  "files": [
    {
      "source": "payload/Contents/Resources/update-probe.txt",
      "target": "Contents/Resources/update-probe.txt",
      "sha256": "<64 位 sha256>"
    }
  ],
  "plugins": [
    { "source": "plugins/0-foo.zip", "sha256": "<64 位 sha256>" }
  ],
  "removePlugins": [],
  "migrations": [
    { "target": "defaults", "op": "set", "key": "update.demoNote", "value": "v4.0.1" }
  ]
}
```

- `files`：覆盖/新增 `Toolbox.app/Contents/` 内文件；`target` 不允许 `..`、绝对路径，禁止 `_CodeSignature`；
- **只改主 App 的更新不要带 `Contents/Library/Helper/ToolboxAgent.app` 的二进制/Info/资源**：虽然 v4.0.4 起 helper 用固定 identifier designated requirement（授权可跨版本匹配），但仍应只在 Agent 真正变更时携带 helper 二进制与 `Contents/Library/Helper/ToolboxAgent.app/Contents/Info.plist`；`UpdateManager` 只自动写主 App 的版本；
- `plugins`：升级时安装/更新插件包；升级包内的插件**不能带 `postInstall`**；原生插件可以随包升级，信任只在权限未增加时保留；
- `removePlugins`：升级时移除插件程序文件，用户数据（`values*.json` / `output/`）移到 `.removed/<id>` 保留区（Keychain 保留），重装或回滚时恢复；回滚点被后续更新覆盖后，保留区可能成为普通遗留数据；
- `minVersion`：低于该版本时拒绝安装；
- 所有 `files`/`plugins` 源文件必须有 `sha256` 且校验通过；
- 不支持升级包安装脚本；数据变化请用 `migrations` 声明。

限制：压缩包 ≤200MB、解压后 ≤500MB、≤5000 文件；拒绝符号链接与路径穿越。

## 3. 声明式数据迁移

```json
{ "target": "defaults", "op": "set", "key": "update.someKey", "value": "new" }
{ "target": "defaults", "op": "remove", "key": "update.oldKey" }
{ "target": "defaults", "op": "rename", "from": "update.old", "to": "update.new" }
{ "target": "json", "file": "modules/com.toolbox.paste/data.json", "op": "set", "path": "a.b", "value": 1 }
{ "target": "json", "file": "modules/com.toolbox.paste/data.json", "op": "remove", "path": "a.b" }
{ "target": "json", "file": "modules/com.toolbox.paste/data.json", "op": "rename", "from": "a.b", "to": "c.d" }
```

- `defaults` 写入 `local.toolbox.state` 偏好；为避免升级包越权改安全配置，键名必须以 `update.` / `migration.` / `toolbox.migration.` 开头（`plugin.*`、`ai.*`、`launchAtLogin` 等安全相关键会被拒绝）；

- `json.file` 是 `~/Library/Application Support/Toolbox/` 下的相对 `.json` 路径，必须存在（`set` 可在不存在时创建）；
- 不支持脚本、表达式、环境变量；不能删除/重命名整个 JSON 根；
- 升级前会快照被迁移的偏好键和文件；回滚时按快照恢复（升级包创建的新键/文件会恢复成不存在）。

## 4. 应用流程与回滚

1. 导入：设置 → 插件 →「导入插件 / 升级包…」或 设置 → 版本管理 →「导入升级包…」；
2. 校验格式、版本、`minVersion`、哈希、核心路径、插件包和迁移；
3. 弹窗确认版本、内容、文件数、是否可回滚；大更新会额外警告不可回滚；
4. 备份整个 `Toolbox.app`、插件目录、被迁移的偏好/JSON 文件；
5. 应用核心文件 → 写入版本号 → 应用插件变更 → 应用迁移 → 重新签名并校验；
6. 任意一步失败自动恢复快照并返回错误；
7. 成功后提示重启：结束设置 App + Agent，1 秒后重新打开 `Toolbox.app`。

回滚：

- 只保留最近一次更新的回滚快照；再次更新会覆盖之前的回滚点；
- 回滚会恢复 `Toolbox.app`、插件目录、被迁移的偏好/JSON 文件；
- 回滚后重启；回滚点随后被消耗；
- 大更新（major 增加）不创建回滚点，并删除旧回滚点。

状态文件：`~/Library/Application Support/Toolbox/updates/state.json`；快照目录：`updates/rollback/`。

## 5. 安全边界

- 目前按产品选择使用 **SHA-256 完整性校验 + 导入确认**，不做发布者数字签名；
- 只应导入自己信任来源的升级包；升级包可以替换 `Toolbox.app` 内任意 `Contents/` 文件，等同本机代码执行；
- 升级包不允许 `postInstall` 脚本；插件包本身仍可按插件规则携带原生 dylib，升级确认会显示插件/迁移数量；
- 核心文件应用后会执行 `codesign --force --deep --sign -` 并 `codesign --verify --deep --strict`；失败会回滚；
- 回滚恢复的是整个 App 快照，会还原更新时之后的 App/插件状态；更新后产生的新用户数据可能被回滚覆盖，请谨慎在更新后立刻回滚。

## 6. 生成工具

```bash
python3 tools/make_update_package.py \
  --version 4.0.1 --name "Toolbox 4.0.1" --notes "..." \
  --payload path/to/payload \
  --plugin path/to/plugin.toolboxplugin.zip \
  --migration '{"target":"defaults","op":"set","key":"update.demoNote","value":"v4.0.1"}' \
  --out /path/to/Toolbox-4.0.1.toolboxupdate.zip
```

示例：`v4.0.1`（可回滚）、`v4.1.0`（只保留最近回滚点）、`v5.0.0`（不可回滚大更新，注意）。
