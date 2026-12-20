# Changelog

## 4.0.9 — 2026-12-20

### Changed

- 加快悬浮球展开/收起动画：毛玻璃展开 0.42s → **0.24s**、扁平 0.34s → **0.22s**、自定义 0.40s → **0.24s**；收起同步缩短到 0.22–0.24s，并轻微降低回弹；
- 展开完成更快，减少等待感。

## 4.0.8 — 2026-12-20

### Fixed

- 修复 v4.0.7 应用内升级后「主设置页英文、悬浮面板中文」：v4.0.7 升级包只带主 App 的 `Contents/Resources/en.lproj/Localizable.strings`，没有带内嵌 helper 的 `Contents/Library/Helper/ToolboxAgent.app/Contents/Resources/en.lproj/Localizable.strings`，导致 helper 缺少英文资源；
- v4.0.8 升级包同时包含主 App 与 helper 的 `en.lproj/Localizable.strings`；发版规范补充两个资源路径的检查；
- 新增回归检查：升级后同时验证外层 App 与 helper 的 `en.lproj` 存在。

## 4.0.7 — 2026-12-20

### Added

- **界面语言设置**：设置 → 语言，可选「跟随系统 / 简体中文 / English」，重启工具箱后生效；
- 新增英文界面资源 `Resources/en.lproj/Localizable.strings`，主设置页、悬浮窗、提示与弹窗支持中英切换；
- 新增英文 GitHub 介绍页 [README.en.md](README.en.md)，中英文 README 顶部互相切换；
- 语言切换弹窗提示重启；语言设置保存在共享偏好，主 App 与 Agent 同时生效。

### Changed

- 版本号 4.0.7；主 App/helper 同步更新；
- 更新记录保持中文；代码注释不翻译（按约定）。

## 4.0.6 — 2026-12-20

### Changed

- 「检查 GitHub 更新」在已是最新版本时，状态提示和弹窗统一为 **「当前已经是最新版」**（含当前版本号）；
- latest Release 请求带时间戳绕过 GitHub CDN 缓存，刚发布的新版本可以立即被检查到；
- 这是 v4.0.5 应用内更新链路的第一次实际验证版本。

## 4.0.5 — 2026-12-20

### Added

- 设置 → 版本管理 →「检查 GitHub 更新」：读取本仓库 GitHub 最新 Release，自动下载对应的 `Toolbox-<版本>.toolboxupdate.zip`，经包结构/SHA-256 校验后弹出安装确认（支持安装并重启）；
- 新增 `GitHubUpdateService`：只接受 `github.com/sxbdgrjm/toolbox/releases/download/...` 的 HTTPS 升级包地址；无更新时提示已是最新，API 限流/网络失败可回退手动导入；
- 新增 `docs/RELEASE.md` 发版工作流：GitHub 同时发布完整 App 包与升级包，上传后清理本机构建/打包产物；
- 自检新增 GitHub Release JSON 解析、版本比较、资产选择与非官方 URL 拒绝用例。

### Changed

- 版本号 4.0.5；helper 与主 App 同步更新；继续使用固定 identifier designated requirement；
- 4.0.4 及更早版本需手动导入一次 4.0.5 升级包后才能使用应用内更新；从 4.0.5 起可直接检查更新。

## 4.0.4 — 2026-12-20

### Fixed

- **AI 模块**：回答气泡的「重新生成 / 复制」从覆盖在气泡右上角的 overlay 改为正文下方独立操作行，不再遮住短回答文字；
- **ad-hoc 签名升级为稳定 designated requirement**：
  - helper 使用 `designated => identifier "local.toolbox.agent"`，主 App 使用 `designated => identifier "local.toolbox.main"`；
  - `build-app.sh`、`install-apps.sh`、`UpdateManager.signAndVerify` 都按此规则签名，外层不再用 `--deep` 覆盖 helper 的 requirement；
  - 这是 AI 修复必须改 helper 二进制后仍能长期保留辅助功能授权的方案；首次从旧 cdhash 授权切到 identifier 授权仍需重新授权一次，之后更新不再失效（TCC 条目按 identifier 规则匹配）。

## 4.0.3 — 2026-12-19

### Fixed

- 修复 v4.0.2 首次升级的引导问题：4.0.1 旧更新器仍会改 helper Info 导致签名失效；4.0.3 由已更新的 4.0.2 更新器应用，helper 保持有效 4.0.0 签名（CDHash `708312…`）；
- 4.0.3 升级包包含有效的 4.0.0 helper 二进制 + Info，不再出现 `Info.plist=not bound`；
- 「修复授权…」同时清理 `Toolbox.app`（`local.toolbox.main`）与 `ToolboxAgent.app`（`local.toolbox.agent`）的旧 TCC 条目，之后只需重新添加 ToolboxAgent；
- 更新修复引导文案：说明 TCC 列表里 Toolbox.app 只是设置外壳，真正需要辅助功能的是内嵌的 ToolboxAgent.app。

## 4.0.2 — 2026-12-19

### Fixed

- **更新/回滚后辅助功能授权失效**：
  - 主 App 发版不再修改 `ToolboxAgent.app` 的 Info.plist；helper 只在 Agent 代码变更时才随升级包更新（同时带二进制和 Info）；
  - `UpdateManager` 只写主 App 版本，不再把 helper 版本强行改成主版本；
  - 4.0.2 升级包特意携带 4.0.0 的 helper 二进制与 Info，恢复旧辅助功能授权绑定的 cdhash；
  - 设置页新增「辅助功能」区：打开系统设置 / 修复授权（`tccutil reset Accessibility local.toolbox.agent` 后引导重新添加 ToolboxAgent）；
  - macOS 27 系统设置使用新 URL `com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility`，旧 URL 回退。
- 插件 `open_settings` 的 `Privacy_Accessibility` pane 也改用新链接。

## 4.0.1 — 2026-12-18

### Changed

- 精简设置页「版本管理」：移除版本规则解释和重复说明，只保留当前版本、导入、可回滚版本、最近记录；
- 合并升级/回滚弹窗与重启提示：一次确认可选「安装并重启 / 仅安装 / 取消」或「回滚并重启 / 仅回滚 / 取消」；
- 移除 `v4.x` / `v5.0.0` 硬编码文案，界面不再需要随大版本手动改字；
- 同步开发手册、插件开发手册/Word、插件协议中的升级包与插件更新说明。

## 4.0.0 — 2026-12-18

### Added

- **版本管理 / 升级包**：与插件共用导入入口，导入时自动识别 `.toolboxupdate.zip`；
- 核心文件、插件包、声明式数据迁移的原子升级；SHA-256 校验 + 导入确认；
- 同 major 小更新单步回滚（只保留最近一次回滚点）；
- 跨 major 大更新不可回滚，应用后清除旧回滚点；
- 升级/回滚后自动重启（结束设置 App 与 Agent，重开外层 Toolbox.app）；
- 升级包生成工具 `tools/make_update_package.py` 与示例包；
- 插件更新保留信任（权限未增加时）。

### Changed

- 版本统一为 **4.0.0**；新增 `VERSION` 单一版本源；
- 设置页新增「版本管理」；插件区导入按钮升级为「导入插件 / 升级包…」；
- 升级包内插件禁止 `postInstall`；升级数据变更使用声明式迁移。

### Fixed

- 原生插件 `entryClass` 归属校验、同名类拒绝、移除不安全 `unload`；
- `postInstall` 失败/超时也按 `resignHost` 重签并 verify；
- 原生 context output 目录、URL scheme 限制、主题切换重建、崩溃提示；
- 重启提示文案与死代码清理（第十二轮审查 P3/P4）。
