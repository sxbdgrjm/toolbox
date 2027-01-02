# Toolbox 升级包规范

本规范说明 v4.2.0 的升级包格式。工具箱从 v4.0.0 起支持升级包，每个包的最低适用版本由 `minVersion` 决定。v4.2.0 正式版升级包要求 v4.1.0 或更高版本，适用于 v4.1.0 和 v4.2.0 各 Beta。

在「设置 → 版本管理 → 导入升级包…」选择 `.toolboxupdate.zip`。也可在「插件 → 导入插件 / 升级包…」选择 ZIP，工具箱会根据 `update.json` 区分升级包与插件包。

## 1. 版本规则

- 正式版使用 `MAJOR.MINOR.PATCH` 三段式版本，Beta 测试版使用 `MAJOR.MINOR.PATCH-beta.XX`（`XX` 为 `01`–`99` 两位数字，例如 `4.2.0-beta.01`）；
- 同一核心版本：`x.y.z-beta.01 < x.y.z-beta.02 < ... < x.y.z`（正式版高于同核心 Beta）；只接受合法格式，`-beta.1`、`-beta.00`、`-beta.100`、`-rc.01` 等会被拒绝；
- 升级包 manifest 的 `version` 与 `minVersion` 都支持上述两种格式，实际版本字符串会写入主 App 的 `CFBundleShortVersionString` / `CFBundleVersion`；
- 只能安装比当前版本更新的包；相同版本或降级会被拒绝；
- 同一 major 内的更新（例如 4.0.1、4.1.0）可回滚，只保留最近一次回滚点；
- 跨 major 更新（例如 4.x → 5.0.0）视为大更新，应用后清除回滚点，永久不可回滚；
- 回滚本身也会消耗回滚点，不能连续回滚到更早版本。

## 2. 包结构

以下示例展示含插件和数据迁移的升级包结构。文件名、迁移和摘要仅作示范，实际内容由打包工具生成，以已发布的升级包为准。

```text
Toolbox-4.2.0.toolboxupdate.zip
├── update.json
├── payload/
│   └── Contents/Resources/update-probe.txt
└── plugins/
    └── 0-foo.zip
```

`update.json` 示例如下。

```json
{
  "format": "toolbox-update",
  "formatVersion": 1,
  "version": "4.2.0",
  "name": "Toolbox 4.2.0",
  "notes": "示例升级包",
  "createdAt": "2027-01-02T00:00:00Z",
  "minVersion": "4.1.0",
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
    { "target": "defaults", "op": "set", "key": "update.demoNote", "value": "v4.2.0" }
  ]
}
```

- `files`：覆盖/新增 `Toolbox.app/Contents/` 内文件；`target` 不允许 `..`、绝对路径，禁止 `_CodeSignature`；
- `UpdateManager` 只自动写入主程序版本。若要同步更新 Agent，请在 `payload/Contents/Library/Helper/ToolboxAgent.app/` 下提供匹配的可执行文件、Info.plist 和变更资源。共享语言资源发生变化时，升级包应同时包含主程序和 Agent 的对应资源。

- `plugins`：升级时安装/更新插件包；升级包内的插件**不能带 `postInstall`**；原生插件可以随包升级，信任只在权限未增加时保留；
- `removePlugins`：升级时移除插件程序文件，用户数据（`values*.json` / `output/`）移到 `.removed/<id>` 保留区（Keychain 保留），重装或回滚时恢复；回滚点被后续更新覆盖后，保留区可能成为普通遗留数据；
- `minVersion`：低于该版本时拒绝安装；
- 所有 `files`/`plugins` 源文件必须有 `sha256` 且校验通过；
- 不支持升级包安装脚本；数据变化请用 `migrations` 声明。

限制：压缩包 ≤200MB、解压后 ≤500MB、≤5000 文件；拒绝符号链接与路径穿越。

## 3. 声明式数据迁移

下列数组展示 `migrations` 中可用的操作。请按需选择，避免对同一个键连续执行相互冲突的操作。

```json
[
  { "target": "defaults", "op": "set", "key": "update.someKey", "value": "new" },
  { "target": "defaults", "op": "remove", "key": "update.oldKey" },
  { "target": "defaults", "op": "rename", "from": "update.old", "to": "update.new" },
  { "target": "json", "file": "modules/com.toolbox.paste/data.json", "op": "set", "path": "a.b", "value": 1 },
  { "target": "json", "file": "modules/com.toolbox.paste/data.json", "op": "remove", "path": "a.b" },
  { "target": "json", "file": "modules/com.toolbox.paste/data.json", "op": "rename", "from": "a.b", "to": "c.d" }
]
```

- `defaults` 写入 `local.toolbox.state` 偏好；为避免升级包越权改安全配置，键名必须以 `update.` / `migration.` / `toolbox.migration.` 开头（`plugin.*`、`ai.*`、`launchAtLogin` 等安全相关键会被拒绝）；

- `json.file` 是 `~/Library/Application Support/Toolbox/` 下的相对 `.json` 路径，必须存在（`set` 可在不存在时创建）；
- 不支持脚本、表达式、环境变量；不能删除/重命名整个 JSON 根；
- 升级前会快照被迁移的偏好键和文件；回滚时按快照恢复（升级包创建的新键/文件会恢复成不存在）。

## 4. 应用流程与回滚

1. 导入：设置 → 插件 →「导入插件 / 升级包…」或 设置 → 版本管理 →「导入升级包…」；
2. 校验格式、版本、`minVersion`、哈希、核心路径、插件包和迁移；
3. 核对版本、变更、文件数和是否可回滚。选择「安装并重启」「仅安装」或「取消」。
4. 确认安装后，工具箱会备份应用、插件目录和涉及迁移的偏好与 JSON 文件。
5. 工具箱应用文件、插件和数据变更，写入版本号，重新签名并校验。安装失败时会尝试恢复快照并报告错误。
6. 选择「安装并重启」后，工具箱自动重启。选择「仅安装」后，请手动重启以运行新版。

回滚：

- 只保留最近一次更新的回滚快照；再次更新会覆盖之前的回滚点；
- 回滚会恢复 `Toolbox.app`、插件目录、被迁移的偏好/JSON 文件；
- 可选择「回滚并重启」或「仅回滚」。成功回滚后，当前回滚点失效。
- 大更新（major 增加）不创建回滚点，并删除旧回滚点。

状态文件：`~/Library/Application Support/Toolbox/updates/state.json`；快照目录：`updates/rollback/`。

## 5. 安全边界

- 目前按产品选择使用 **SHA-256 完整性校验 + 导入确认**，不做发布者数字签名；
- 只应导入自己信任来源的升级包；升级包可以替换 `Toolbox.app` 内任意 `Contents/` 文件，等同本机代码执行；
- 升级包不允许 `postInstall` 脚本；插件包本身仍可按插件规则携带原生 dylib，升级确认会显示插件/迁移数量；
- 工具箱使用 ad-hoc 签名，先签内嵌 Agent，再签主程序。两者的指定要求分别使用 `local.toolbox.agent` 和 `local.toolbox.main`。最后运行 `codesign --verify --deep --strict` 校验整个应用。
- 回滚会用升级前的快照覆盖应用、插件目录及涉及迁移的数据。回滚前请另行备份更新后新增或修改的重要内容。

## 6. 生成工具

```bash
python3 tools/make_update_package.py \
  --version 4.2.0 --min-version 4.1.0 --name "Toolbox 4.2.0" --notes "..." \
  --payload path/to/payload \
  --plugin path/to/foo.zip \
  --migration '{"target":"defaults","op":"set","key":"update.demoNote","value":"v4.2.0"}' \
  --out /path/to/Toolbox-4.2.0.toolboxupdate.zip
```

同主版本更新（如 v4.1.0 → v4.2.0）可回滚一次。跨主版本更新（如 v4.2.0 → v5.0.0）会清除已有回滚点。
