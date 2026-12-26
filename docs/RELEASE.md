# Toolbox 发版工作流（v4.0.5 起）

目标：**一次发版同时上传完整 App 包和升级 zip；上传完成后清理本机打包产物**。GitHub Release 是唯一发布源，应用内更新直接读取它。

## 1. 版本与构建

1. 改 `VERSION`（x.y.z），同步 `CHANGELOG.md`、README 的版本/下载表/路线图；
2. 版本号 / 构建号只有 `VERSION` 一个来源：`build-main.sh` 与 `build-agent.sh` 会把产物里两份 `Info.plist` 的 `CFBundleShortVersionString` 与 `CFBundleVersion` 都写成 `VERSION` 的点分版本（如 `4.0.9`），`build-app.sh` 再兜底写一次主 App；两份源 `Info.plist` 保持与 `VERSION` 同步即可（Xcode 构建直接使用源 plist）。`CFBundleVersion` 不再使用 `409` 这类手工数字，也不再用 `major*10000+minor*100+patch`（`4.1.100` 会与 `4.2.0` 碰撞）；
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

1. 提交并推送源码（例如 `feat(update): v4.0.5 GitHub 更新`），打/推 tag `v4.0.5`；
2. 在 GitHub 创建对应 Release，标题 `Toolbox v4.0.5`，正文写更新内容和安装/权限说明；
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

应用内更新只读取 **latest Release**；如果只想发布测试版，请先不要把它设为 Latest，避免 4.0.5+ 用户自动拿到。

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
