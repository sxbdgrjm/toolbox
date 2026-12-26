# Toolbox 发版工作流（v4.0.5 起）

目标：**一次发版同时上传完整 App 包和升级 zip；上传完成后清理本机打包产物**。GitHub Release 是唯一发布源，应用内更新直接读取它。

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

1. 改 `VERSION`（正式版 `x.y.z`，Beta 为 `x.y.z-beta.xx`），同步 `CHANGELOG.md`、README 的版本/下载表/路线图；
2. 版本号 / 构建号只有 `VERSION` 一个来源：`build-main.sh` 与 `build-agent.sh` 会把产物里两份 `Info.plist` 的 `CFBundleShortVersionString` 与 `CFBundleVersion` 都写成 `VERSION`（如 `4.0.9` 或 `4.2.0-beta.01`），`build-app.sh` 再兜底写一次主 App；两份源 `Info.plist` 保持与 `VERSION` 同步即可（Xcode 构建直接使用源 plist）。`CFBundleVersion` 不再使用 `409` 这类手工数字，也不再用 `major*10000+minor*100+patch`（`4.1.100` 会与 `4.2.0` 碰撞）；
3. 构建并自检：

```bash
./build-app.sh
build/Toolbox.app/Contents/MacOS/Toolbox --self-test
build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app/Contents/MacOS/ToolboxAgent --self-test
codesign --verify --deep --strict build/Toolbox.app
codesign -d -r- build/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app
```

辅助功能权限只与 helper 的 `identifier "local.toolbox.agent"` designated requirement 绑定；保持 v4.0.4 以来的签名规则，不要退回 ad-hoc cdhash 签名。

## 2. 准备两个发布资产

命名必须固定，应用内更新按这个规则选择资产：

| 资产 | 必需 | 说明 |
|---|---|---|
| `Toolbox-<version>.toolboxupdate.zip` | 是 | 应用内更新/手动导入用；只含 `update.json` 与 `payload/` 内容 |
| `Toolbox-<version>-macOS-arm64.zip` | 是 | 完整 `Toolbox.app`（首次安装用；GitHub Release 不能直接放目录，所以 `.app` 放进 zip） |
| `SHA256SUMS.txt` | 建议 | 两个 zip 的 SHA-256 |

生成升级包（只放本次变更的核心文件；不要放整个 App 或用户数据。**改了语言资源时必须同时放两份**：`Contents/Resources/en.lproj/Localizable.strings` 和 `Contents/Library/Helper/ToolboxAgent.app/Contents/Resources/en.lproj/Localizable.strings`；只放外层会导致升级后主设置页英文、悬浮面板仍中文 — v4.0.7 的教训）：

```bash
# 见 tools/make_update_package.py 的 --payload 结构；输出到临时目录，不要提交 git
# --build 仅作为历史元数据保留（可选），不再决定 CFBundleVersion；构建号统一取 VERSION 的点分版本。
python3 tools/make_update_package.py --version 4.0.5 --name "Toolbox 4.0.5" \
  --payload /tmp/payload-4.0.5 --build 405 --min-version 4.0.0 \
  --out /tmp/Toolbox-4.0.5.toolboxupdate.zip
```

完整 App 包用 `ditto -c -k --norsrc --keepParent build/Toolbox.app ...zip`（不要带 `__MACOSX` AppleDouble；用 `unzip` 解压后也要能通过 codesign）。

> **不要**把发布用 zip/app 提交到 Git；`.gitignore` 已忽略 `build/`、`.build/` 等构建产物（`docs/plugins/` 的示例 zip 是例外，需要入库）。Release 附件是发布渠道。

## 3. 发布 GitHub Release

### 正式版（vx.y.z）

1. 提交并推送源码（例如 `feat(update): v4.0.5 GitHub 更新`），打/推 tag `v4.0.5`；
2. 在 GitHub 创建对应 Release，标题 `Toolbox v4.0.5`，正文写更新内容和安装/权限说明；**不要勾选 Pre-release**；
3. 同时上传：
   - `Toolbox-4.0.5.toolboxupdate.zip`（应用内更新必需）
   - `Toolbox-4.0.5-macOS-arm64.zip`（完整 App）
   - `SHA256SUMS.txt`
4. 确认 Release 不是 draft，且 `https://api.github.com/repos/sxbdgrjm/toolbox/releases/latest` 返回的是新 tag；
5. 下载新 Release 的两个 zip 做一次校验：

```bash
shasum -a 256 -c SHA256SUMS.txt
# 解压完整 App 后
codesign --verify --deep --strict Toolbox.app
```

正式版用户的应用内更新只读取 **latest Release**，拒绝任何 prerelease 或 Beta tag。

### Beta 测试版（vx.y.z-beta.xx）

1. 先在 `main`（或 Beta 分支）提交 Beta 支持与改动，打 tag `vx.y.z-beta.xx`；
2. GitHub 创建 Release，标题 `Toolbox vx.y.z-beta.xx`，正文注明测试版与已知问题；**勾选 Pre-release，不要设为 Latest**（保持 `/releases/latest` 是当前正式版）；
3. 上传同规则的三个资产，版本串包含 `-beta.xx`；生成升级包时 `--version` 必须写完整版本（例如 `--version 4.2.0-beta.01`）；
4. 校验 Beta Release：`GET /repos/sxbdgrjm/toolbox/releases?per_page=30` 中能看到该 tag 且 `prerelease=true`，同时 `/releases/latest` 仍是正式版 tag；
5. 用上一个支持 Beta 的版本（例如 v4.2.0-beta.01 之后发布 `v4.2.0-beta.02` 时）打开设置 → 版本管理，开启「接收 Beta 测试版更新」后检查更新，应选择该 Beta；再用正式版默认关闭开关，检查更新不应拿到 Beta。

> **首个 Beta 的引导限制**：v4.1.0 及更早版本不认识 `-beta.xx` 版本号，也不检查 Pre-release，因此无法通过应用内更新或导入升级包进入第一个 Beta（`v4.2.0-beta.01`）。首次进入 Beta 必须下载完整 App zip 手动覆盖安装；从 `v4.2.0-beta.01` 起，后续 Beta 更新走应用内 Beta 通道。首个 Beta 的升级包仍按规范上传，供后续测试版间升级与资产校验使用。

> 升级包资源检查：解压 `Toolbox-<version>.toolboxupdate.zip` 后确认同时存在
> `payload/Contents/Resources/en.lproj/Localizable.strings` 与
> `payload/Contents/Library/Helper/ToolboxAgent.app/Contents/Resources/en.lproj/Localizable.strings`；
> 并用旧安装副本模拟升级后检查 helper 内资源是否存在。

## 4. 上传后清理本机打包文件

**上传并校验完成后**，删除本机可再生成的打包/构建产物，释放磁盘；保留源码、`/Applications/Toolbox.app` 和用户数据。

```bash
# 项目内构建产物（build 软链指向 ~/Library/Caches/ToolboxBuild）
rm -rf .build
rm -rf ~/Library/Caches/ToolboxBuild/*
# 升级包 / App 包临时文件（按实际路径）
rm -rf /tmp/toolbox-release-* /tmp/Toolbox-*.zip /tmp/payload-*
# 桌面上由本次发布生成的 zip（不要删用户的插件或无关文件）
rm -f ~/Desktop/Toolbox-*.toolboxupdate.zip ~/Desktop/Toolbox-*-macOS-arm64.zip
```

保留：

- 源码和 `docs/assets`（仓库内容）；
- `/Applications/Toolbox.app`（你正在使用的 App）；
- `~/Library/Application Support/Toolbox/`（更新状态、回滚快照、用户数据/插件）；
- 旧 Release 的 GitHub 附件（不需要本机副本）。

清理后重新运行 `./build-app.sh` 可以完整重建；因此不要把清理当成删除源码。

## 5. 应用内更新行为（给用户）

- 设置 → 版本管理 →「检查 GitHub 更新」；
- 读取 `releases/latest`，比较 SemVer；只有版本更高时才显示下载；
- 下载 `Toolbox-<version>.toolboxupdate.zip` 到临时目录，校验 zip 结构、`update.json` 及每个文件的 SHA-256；
- 弹出确认（安装并重启 / 仅安装 / 取消）；**不会静默安装**；
- 失败时状态栏会给出原因，用户仍可手动「导入升级包…」；
- GitHub API 匿名配额、网络不可达或脚本权限不足时，不影响手动导入。
