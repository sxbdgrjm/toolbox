# Changelog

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
