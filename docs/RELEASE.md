# Toolbox 发布流程

GitHub Releases 是工具箱的发布渠道。每次发布都要上传完整应用包、升级包和校验文件。公开下载验证通过后，再清理本次生成的临时文件。

## 0. 版本与发布通道

| 通道 | 版本 / tag 规则 | GitHub Release 设置 | 应用内更新读取 |
|---|---|---|---|
| 正式版 | `x.y.z` / `vx.y.z`（如 `v4.2.0`） | 不勾选 Pre-release，可设为 Latest；`/releases/latest` 返回它 | 默认只读 `/releases/latest`，拒绝 prerelease 和 Beta tag |
| Beta 测试版 | `x.y.z-beta.xx` / `vx.y.z-beta.xx`（`xx` 为 01–99 两位数字，如 `v4.2.0-beta.01`） | **必须勾选 Pre-release**，不要设为 Latest；`/releases/latest` 保持正式版 | 设置 → 版本管理 →「接收 Beta 测试版更新」开启后读取 `/releases?per_page=30` |

版本与优先级规则：

- Beta 只接受小写 `-beta.01` 到 `-beta.99`；`-beta.1`、`-beta.001`、`-beta.00`、`-beta.100`、`-rc.01` 等都无效；
- 同一核心版本：`x.y.z-beta.01 < x.y.z-beta.02 < ... < x.y.z`（正式版高于所有同核心 Beta）；
- 发布 `x.y.z` 正式版后不要再补发同核心 Beta；后续测试版使用更高核心版本（例如 `4.3.0-beta.01`）；
- Beta Release 必须与实际 tag 类型一致：Beta tag 必须 `prerelease: true`，正式 tag 必须 `prerelease: false`；应用内 Beta 通道只接受满足该一致性的 Release，并按 SemVer 选择高于当前版本的最高版本；
- 正式版默认关闭 Beta 检查，Beta 版本首次启动默认开启；用户可在设置页切换，选择保存到共享偏好 `update.includeBeta`（`update.*` 在升级包迁移白名单内）；
- Release 资产名跟随完整版本号：`Toolbox-<version>.toolboxupdate.zip`、`Toolbox-<version>-macOS-arm64.zip`、`SHA256SUMS.txt`（例如 `Toolbox-4.2.0-beta.01.toolboxupdate.zip`）。

## 1. 版本与构建

1. 更新 `VERSION`，同步两份源 Info.plist、`CHANGELOG.md` 和中英文 README。正式版更新下载链接，Beta 版保留正式版入口。
2. 构建脚本以 `VERSION` 为准。主程序和 Agent 的 `CFBundleShortVersionString` 与 `CFBundleVersion` 均使用完整版本号，包括 Beta 后缀。用 Xcode 构建时也应检查两份源 Info.plist。
3. 构建并自检：

```bash
./build-app.sh
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test
codesign --verify --deep --strict build/Toolbox.app
codesign -d -r- build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app
```

检查 Agent 的指定要求是否为 `identifier "local.toolbox.agent"`，并用同一命令检查主程序的 `local.toolbox.main`。固定标识有助于减少升级后重复请求辅助功能授权的情况。

## 2. 准备两个 ZIP 包和校验文件

应用内更新按版本号和文件名查找升级包。发布时请使用下列名称。

| 资产 | 必需 | 说明 |
|---|---|---|
| `Toolbox-<version>.toolboxupdate.zip` | 是 | 供应用内更新和手动导入，包含 `update.json` 和清单引用的文件 |
| `Toolbox-<version>-macOS-arm64.zip` | 是 | 完整 `Toolbox.app`（首次安装用；GitHub Release 不能直接放目录，所以 `.app` 放进 zip） |
| `SHA256SUMS.txt` | 是 | 两个 zip 的 SHA-256 |

以 v4.2.0 为例，在临时目录准备 `payload/Contents/`，放入相对最低支持版本所需的全部变更文件。排除用户数据和应用签名目录。若语言资源有变动，主程序与 Agent 的英文资源必须同时更新。详见[升级包规范](UPGRADE-PACKAGE.md)。

```bash
# 先准备 /tmp/payload-4.2.0/Contents/，将输出写到仓库以外。
python3 tools/make_update_package.py --version 4.2.0 --name "Toolbox 4.2.0" \
  --payload /tmp/payload-4.2.0 --min-version 4.1.0 \
  --out /tmp/Toolbox-4.2.0.toolboxupdate.zip
```

在仓库根目录生成完整应用包和校验文件。生成前请确认输出目录中没有同名旧文件。

```bash
ditto -c -k --norsrc --keepParent build/Toolbox.app /tmp/Toolbox-4.2.0-macOS-arm64.zip
(cd /tmp && shasum -a 256 Toolbox-4.2.0-macOS-arm64.zip Toolbox-4.2.0.toolboxupdate.zip > SHA256SUMS.txt)
```

> **不要**把发布用 zip/app 提交到 Git；`.gitignore` 已忽略 `build/`、`.build/` 等构建产物（`docs/plugins/` 的示例 zip 是例外，需要入库）。Release 附件是发布渠道。

## 3. 发布 GitHub Release

### 正式版（vx.y.z）

1. 确认 `VERSION`、两份源 Info.plist、变更记录和中英文 README 一致。发布提交后，为该提交创建并推送对应标签，如 `v4.2.0`。
2. 创建 Release 草稿，填写更新内容、系统要求、适用的旧版本及安装说明。按第 2 节上传三个附件，并核对版本号和摘要。
3. 发布时关闭 Pre-release，将正式版设为 Latest。确认 `/releases/latest` 返回对应标签，且 `draft` 和 `prerelease` 均为 `false`。
4. 从公开发布页重新下载三个附件，在下载目录运行以下命令。解压后还需检查 Agent 签名，并按最低支持版本验证升级和回滚。

```bash
shasum -a 256 -c SHA256SUMS.txt
unzip "Toolbox-4.2.0-macOS-arm64.zip"
codesign --verify --deep --strict Toolbox.app
codesign --verify --deep --strict Toolbox.app/Contents/Library/Helper/ToolboxAgent.app
```

### Beta 测试版（vx.y.z-beta.xx）

1. 先在 `main`（或 Beta 分支）提交 Beta 支持与改动，打 tag `vx.y.z-beta.xx`；
2. GitHub 创建 Release，标题 `Toolbox vx.y.z-beta.xx`，正文注明测试版与已知问题；**勾选 Pre-release，不要设为 Latest**（保持 `/releases/latest` 是当前正式版）；
3. 上传同规则的三个资产，版本串包含 `-beta.xx`；生成升级包时 `--version` 必须写完整版本（例如 `--version 4.2.0-beta.01`）；
4. 校验 Beta Release：`GET /repos/sxbdgrjm/toolbox/releases?per_page=30` 中能看到该 tag 且 `prerelease=true`，同时 `/releases/latest` 仍是正式版 tag；
5. 用上一个支持 Beta 的版本（例如 v4.2.0-beta.01 之后发布 `v4.2.0-beta.02` 时）打开设置 → 版本管理，开启「接收 Beta 测试版更新」后检查更新，应选择该 Beta；再用正式版默认关闭开关，检查更新不应拿到 Beta。

> **旧版兼容性**　v4.1.0 及更早版本无法识别 Beta 版本号。使用 v4.1.0 的用户可先更新到 v4.2.0 正式版，再开启测试版通道。v4.2.0 各 Beta 可直接升级到 v4.2.0 正式版，反向操作会被视为降级。

> 升级包资源检查：解压 `Toolbox-<version>.toolboxupdate.zip` 后确认同时存在
> `payload/Contents/Resources/en.lproj/Localizable.strings` 与
> `payload/Contents/Library/Helper/ToolboxAgent.app/Contents/Resources/en.lproj/Localizable.strings`；
> 并用旧安装副本模拟升级后检查 helper 内资源是否存在。

## 4. 上传后清理本机打包文件

确认 GitHub 上的三个附件都能下载，校验、升级与回滚测试均通过，再清理本次生成的临时目录、ZIP 和构建副本。先核对实际路径，尤其要检查 `build` 软链接指向的位置。可用 `./build-app.sh` 重新构建。

保留源码、文档与示例插件、已安装的 `/Applications/Toolbox.app`、安装备份和 `~/Library/Application Support/Toolbox/` 下的用户数据及回滚快照。保留 GitHub 上历次发布的附件。

## 5. 应用内更新行为

- 在「设置 → 版本管理」点击「检查 GitHub 更新」。未开启测试版通道时只查询最新正式版，开启后还会比较符合版本规则的预发布版。已保存的选择优先于版本默认值。
- 检测到新版本后，工具箱下载匹配的升级包，检查 ZIP 结构、清单及文件哈希。用户可以选择「安装并重启」「仅安装」或「取消」。
- GitHub API 限流或不可用时，工具箱会尝试通过 Release Atom 订阅源确认版本。若订阅源显示有更新，界面会提示用户到发布页手动下载，再选择「导入升级包…」。
