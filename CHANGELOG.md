# Changelog

## 4.2.0 — 2027-01-02

本次正式版汇集了 v4.2.0 Beta 1 至 Beta 10 的改动，适用于运行 macOS 14 或更高版本的 Apple Silicon Mac。

### 相比 v4.1.0 的主要变化

- **设置和首页**　新版采用新的应用图标。设置窗口分为八个分类，跟随 macOS 的浅色或深色外观。首页卡片可以拖动排序、置顶和更改图标颜色，也可以恢复默认布局。
- **文本模板**　启用动态变量后，可以在粘贴时插入日期、时间和自定义内容。使用 `{{clipboard}}` 时，工具箱会先请求确认，再读取剪贴板。
- **计算器和悬浮球**　计算器新增科学函数和五类单位换算，可查看最近 50 条计算记录。把面板收起后，在悬浮球上滚动即可选择模块，单击打开，右键查看菜单。悬浮球也可以在屏幕两侧自动隐藏。
- **诊断日志**　按级别筛选，搜索操作名、请求编号或 HTTP 状态码，只复制筛选结果，或清空日志。详细诊断默认关闭。日志在后台写入，过滤凭据，无法解析的行仅显示警告，不展示原文。
- **版本管理**　可选择接收 Beta 更新。遇到 GitHub API 限流时，工具箱会尝试通过发布订阅源检查版本。检查失败时会显示提示。
- **中英文界面**　补齐设置、插件、闹钟、更新和回滚等界面的英文提示。英文界面支持按英文或中文搜索内置模块和命令，例如 `calculator`、`theme` 和 `settings`。

### 正式版修复

修复了 Beta 10 中部分文本被误译的问题。用户输入、模板、对话标题、快捷方式的名称、目标和分组、插件内容以及搜索结果都保留原文。「新对话」「未分组」等内置默认名称仍随界面语言切换。

### 升级和验证

- 主程序、内嵌 Agent 和两份源 Info.plist 的版本号均为 `4.2.0`。
- v4.1.0 和 v4.2.0 各 Beta 可使用 `Toolbox-4.2.0.toolboxupdate.zip` 升级。升级包的 `minVersion` 为 `4.1.0`。首次安装或从更早版本升级，请下载[完整应用包](https://github.com/sxbdgrjm/toolbox/releases/tag/v4.2.0)。
- 主程序的中英文设置预览各通过 18 项。Agent 的中英文自检各通过 60 项。

## 4.2.0-beta.10 — 2027-01-02

- 悬浮窗补充闹钟、计时器、快捷方式、粘贴、AI、联网搜索、插件运行器和 Markdown 复制菜单的英文提示。闹钟的星期、日期和倒计时跟随界面语言。
- 插件脚本、GitHub 更新、安装包校验、回滚和重启错误支持中英文，保留文件名、退出码与 HTTP 状态码。已有模板、对话和用户输入保持原样。
- 日志增加对 `accessKey`、`authKey` 及其大小写、空格、下划线和连字符变体的脱敏。详细诊断默认关闭，异常行仍隐藏原文，原生插件仍只接受四个固定事件。
- 增加 Agent 本地化自检，验证动态参数和嵌套错误，扩展凭据脱敏测试。同步插件开发手册第 2.5 版。

## 4.2.0-beta.09 — 2027-01-02

- 补全英文设置中的插件导入确认、权限说明、信任与删除、数据备份、辅助功能修复和主题预设提示。保留系统浅色与深色外观。
- 详细诊断改为后台串行写入。旧版或不完整的记录在列表中显示警告，复制时也只保留提示。新增对 `secret_key`、`privateKey` 和 `key` 的脱敏。
- 原生插件可上报四种固定事件，详见[插件开发手册](docs/PLUGIN-AUTHORING-GUIDE.md)。其他文本会被丢弃。插件 HTTP 请求在超时边界成功时，日志按实际结果记录。
- 新增诊断开关、文件锁竞争、异常行和 HTTP 回调顺序自检，验证脱敏发生在截断之前。同步插件开发手册第 2.4 版。

## 4.2.0-beta.08 — 2027-01-02

- 设置窗口恢复 macOS 标准标题栏、侧栏和分组表单。移除 Beta 7 的彩色背景、自绘玻璃层和悬浮选中框。窗口由系统管理深浅色外观和强调色。
- 语言、推理等级、字体和日志级别改用系统分段控件。诊断日志用颜色圆点配合文字标识级别，保留筛选、搜索和复制逻辑。
- 设置页自检覆盖八页中英文深浅色预览，增加小窗口拖动排序测试。保留悬浮窗主题、插件权限、Keychain、日志隐私过滤及 GitHub 限流兜底。
- 更新中英文 README、开发手册和插件开发手册第 2.3 版。仅支持 Apple Silicon、macOS 14 或以上。Beta 1～7 可使用应用内更新。

## 4.2.0-beta.07 — 2027-01-02

- 重做设置窗口的八个页面，采用分组悬浮侧栏、彩色图标与圆角卡片。macOS 26 起为导航和按钮启用原生 Liquid Glass，旧系统回退到系统材质。支持减少透明度和减少动态效果。
- 统一日志分段筛选、搜索框、复制按钮与其他设置页面的外观。保留详细诊断默认关闭、隐私过滤、日志轮转和 GitHub 限流兜底。
- 修复英文界面的 AI 同步及登录项状态提示，优化主题说明换行。主程序自检覆盖这些翻译，登录项预览使用独立模拟数据。
- 源码安装脚本新增备份放入 `backups/installs.noindex/`。更新中英文 README、开发手册及插件开发手册第 2.2 版。
- 仅支持 Apple Silicon 和 macOS 14 及以上。Beta 1～6 支持应用内升级，首次安装请用完整 App 包。

## 4.2.0-beta.06 — 2027-01-02

- **诊断**：新增默认关闭的详细模式。AI 对话与连接测试、联网搜索、插件和脚本、文件读写、GitHub API / Atom / 下载与 Keychain 操作记录本地请求编号、耗时、结果和适用的状态字段。保留 512 KB × 2 轮转与跨进程锁。
- **隐私**：写入和读取时过滤常见 API Key、Token、Cookie 和路径。移除日志中的命令、插件输出、完整错误与文件名。详细事件不接收聊天正文或剪贴板内容。Keychain、聊天保存格式和插件权限无变化。
- **设置**：彩色分类图标，内嵌中英文日志页，支持浅色和深色、时间列、级别标记、搜索与计数。复制只取筛选结果，清空仍作用于全部本机日志。
- **验证**：Agent 新增隐私、筛选复制、并发请求三项自检，共 55 项。主程序补充最小窗口深色日志预览。保留 Beta 5 限流提示和 Release Atom 兜底。
- **发布**：Apple Silicon，macOS 14+。Beta 1～5 可在应用内升级。正式版用户首次进入 Beta 请使用完整 App 包。

## 4.2.0-beta.05 — 2027-01-01

> 第五个 Beta：修复检查更新失败时没有可见提示，以及 GitHub API 限流时无法显示“当前已经是最新版”的问题。

### Fixed

- **检查失败必须可见**：连接失败、GitHub API 限流、HTTP 错误或结果无法解析时弹窗提示具体原因，可选择“重试”“打开发布页”或关闭；不再只更新页面底部状态与日志。
- **API 限流时仍能确认已是最新版**：优先请求 GitHub API；遇到限流、网络/HTTP 故障时改用不消耗 API 配额的 Release Atom 源确认版本。已是最新版时显示“当前已经是最新版”，并注明是通过发布页确认；发现更新但 API 不可用时提示打开发布页手动下载，不自动下载未经 API 校验的资产。
- **手动下载入口**：发布页地址只接受合法 SemVer tag，固定打开本项目 GitHub Releases 页面。
- **自检**：新增 `github update fallback`，覆盖 Release Atom 解析、非法输入与外部仓库链接拒绝、Beta/正式通道“已是最新版”判断、发现更新时提示手动下载、兜底错误范围与发布页 URL 校验；Agent 自检共 52 项。

### Changed

- 版本号 `4.2.0-beta.05`；主 App、内嵌 helper 与两份源 `Info.plist` 同步；
- Beta 1～Beta 4 可通过应用内更新升级；已安装同版本早期本地候选包的用户，请用完整 App 包覆盖。

## 4.2.0-beta.04 — 2027-01-01（修订一）

> 第四个 Beta：新的设置导航与应用图标，首页布局拖动、模板动态变量、计算器科学/换算/历史与悬浮球便捷操作；本版同时包含修订一的卡片/设置拖动与控件完善。

### Changed

- 版本号 `4.2.0-beta.04`；主 App、内嵌 helper 与两份源 `Info.plist` 同步；
- 新应用图标。可缩放的设置窗口改用八项侧栏导航，设置侧栏跟随系统明暗，直接读取包内图标。设置与计算器共用玻璃或扁平分段控件。悬浮窗默认首页、三套主题和悬浮球图案沿用 Beta 3。
- 首页布局支持按组拖动六个内置模块、置顶、自定义图标颜色和恢复默认布局。悬浮窗可直接拖动卡片，单击打开，右键置顶。设置列表可拖动手柄、图标或名称。插件仍按原规则排序。

### Added

- 「插入变量」菜单内置用法示例，模板支持可选日期、时间、剪贴板和命名填空。复制保留原文，动态粘贴在确认时读取剪贴板，填空内容不保存。
- 计算器增加科学函数、幂、常数、五类单位换算，以及本次运行中可回填和清空的最近 50 条成功计算。
- 悬浮球支持滚轮预选模块、点击打开和右键直达。通用设置可开启左右贴边自动隐藏，默认关闭。
- [开发日志](docs/BETA4.md) 和[开发手册](docs/DEVELOPER-HANDBOOK.md)记录实现及验证范围。
- 自检扩展至 51 项，覆盖卡片拖动、设置预览语言与明暗、计算器、模板变量等；Agent 自检 51 项全部通过，预览失败 0 项。
- Beta 1、Beta 2、Beta 3 可通过应用内更新升级；已安装同版本早期本地候选包的用户，请用完整 App 包覆盖。

## 4.2.0-beta.03 — 2026-12-31

> 第三个 Beta 包含上一轮 5 项修复及候选版复查的 9 项修复。本次重点保护 AI 聊天记录、升级中的数据和回滚点。

### Fixed

- **01 回滚中途失败消耗 JSON 备份**：回滚前完整预检 App、插件、defaults 与全部迁移快照；恢复 JSON 改为“快照复制到目标同目录唯一临时文件 → 原子替换”，快照本体保留到整次回滚提交成功后才随回滚目录清理；异常退出清理临时文件；
- **02 回滚失败时当前插件目录已被删除**：回滚前暂存当前 App、插件目录（含原本不存在标记）、defaults 与 JSON；迁移、App 替换或重签任一步失败时撤销到回滚前状态；全部成功后才清理暂存并提交回滚点。旧版有/无插件目录均可重试；撤销快照缺失时按失败处理，不静默跳过或误删 JSON；
- **03 FinderInfo 导致升级/自动恢复重签失败**：运行时签名前定向移除 `com.apple.FinderInfo` / `com.apple.ResourceFork`（覆盖外层 App 与内嵌 helper 根目录及所有子文件），保留其他扩展属性；codesign 失败信息包含具体目标与原因；构建脚本原有 `xattr -cr` 清理保留；
- **04 rename 源与目标重叠可能删数据**：迁移校验与执行阶段都拒绝 defaults 同名 rename、JSON 同名/祖先/后代 rename；`a` → `ab`、`update.a` → `update.ab` 等仅字符串前缀相同的独立键仍允许；
- **05 并发追加诊断日志丢记录**：AppLog 使用独立锁文件 `flock` 覆盖大小检查、轮转、创建、追加、清空与读取；写入改为 `O_APPEND` 并处理 EINTR/短写，避免 seek 与 write 竞争；
- **自检**：新增 `update rollback transaction`、`update rollback undo stages`、`migration path conflicts`；`update signed bundle` 覆盖干净包/外层 FinderInfo/helper FinderInfo 三种场景，校验严格签名、固定 designated requirement 与无关属性保留；`app log store` 增加双实例、双进程（各 1500 条、合计 3000 条完整唯一）与轮转边界完整性回归；另增 4 组测试，合计 44 项。

### 候选版复查

- **AI 对话**。重试绑定到原会话、问题和失败回复，切换会话后不会误删其他回答。流式响应在没有结束信号时中断，已收到的内容会保留并标记为中断。
- **设置自检**。设置预览从启动时起使用独立的更新目录、插件目录及偏好，避免自检清除正在使用的回滚点。
- **迁移**。拒绝数组或字典中嵌套的非法偏好值。向 JSON 路径写入时检查中间节点类型，避免覆盖数组、标量或 null。
- **更新与回滚**。更新目录加非阻塞事务锁，刷新页面时不会把正在进行的更新当作中断事务。回滚前和提交前核对主 App 的标识、版本和可执行文件。
- **插件刷新**。回滚状态保存成功后再加载插件，升级失败自动恢复时在主线程刷新插件。

### Changed

- 版本号 `4.2.0-beta.03`；主 App、内嵌 helper 与两份源 `Info.plist` 同步；
- Beta 1、Beta 2 可通过应用内更新升级。已安装同版本早期本地候选包的用户，请用完整 App 包覆盖。

## 4.2.0-beta.02 — 2026-12-26

> 第二个 Beta：新增「诊断日志」功能，方便排查启动、更新、回滚与 Agent 启动问题。v4.2.0-beta.01 已支持 Beta 通道，可直接在应用内检查更新并下载本版本。

### Added

- **诊断日志**：新增共享 `AppLog`（`Apps/Shared/AppLog.swift`），写入 `~/Library/Application Support/Toolbox/logs/toolbox.log`；目录权限 `0700`、文件权限 `0600`；单文件 512 KB 自动轮转为 `toolbox.log.1`（约保留 1 MB）；多行/制表符转义为单行、单条超长截断，写日志失败不影响主流程；
- **已埋点事件**：主程序 / Agent 启动与退出（含版本号）、GitHub 更新检查（当前版本、Beta 开关、结果、错误）、发现与下载新版本（tag、资产名、字节数）、升级包校验 / 安装 / 回滚、启动时未完成事务恢复、自动重启失败、PanelLauncher 启动失败 / 超时 / 版本不匹配等；日志不记录 AI Key、剪贴板、对话正文或插件数据值；
- **设置页入口**：设置 → 诊断日志，支持查看日志（独立窗口、可滚动、可选中文字、可刷新）、复制最近日志、打开日志目录；日志窗口支持复制全部、在 Finder 中显示、确认后清空；
- **本地化**：新增诊断日志相关中英文文案；升级包同时包含主 App 与 helper 两份 `en.lproj/Localizable.strings`；
- **自检**：新增 `app log store` 测试（格式、换行转义、消息截断、轮转、体积上限、文件/目录权限、清空），SelfTest 共 37 项。

### Fixed

- 修正 Beta 版本在从未保存过 Beta 开关偏好时被 `UserDefaults.boolean(forKey:)` 误判为关闭的问题：改用 `object(forKey:) as? Bool` 区分“未设置”和“明确关闭”，Beta 版本首次启动保持默认开启，正式版默认关闭；用户已保存的选择不受影响。

### Changed

- 版本号 `4.2.0-beta.02`；主 App、内嵌 helper、两份源 `Info.plist` 与英文语言资源同步；
- 错误与诊断日志内容保持中文（与代码注释、更新记录一致）；设置界面文案支持中英切换；
- GitHub Release 继续以 Pre-release 发布，不占用 Latest；资产为 `Toolbox-4.2.0-beta.02.toolboxupdate.zip`、`Toolbox-4.2.0-beta.02-macOS-arm64.zip` 与 `SHA256SUMS.txt`。

## 4.2.0-beta.01 — 2026-12-26

> 首个 Beta 测试版：加入 Beta 更新通道与版本命名规则 `vx.y.z-beta.xx`，用于验证测试版发布/更新链路。GitHub Release 标记为 Pre-release，不占用 Latest（v4.1.0 保持正式最新版）。

### Added

- **Beta 更新通道**：设置 → 版本管理新增「接收 Beta 测试版更新」开关；Beta 版本首次启动默认开启，正式版默认关闭，用户可随时切换；选择保存到共享偏好 `update.includeBeta`（`update.*` 迁移白名单内）；
- **Beta 版本规则**：`SemVer` 支持 `x.y.z-beta.xx`（`xx` 为 `01`–`99` 两位序号）；同核心版本优先级 `x.y.z-beta.01 < x.y.z-beta.02 < ... < x.y.z`；拒绝 `-beta.1`、`-beta.001`、`-beta.00`、`-beta.100`、`-rc.01` 等非法格式；
- **GitHub Pre-release 选择**：开启 Beta 后读取 `/releases?per_page=30` 列表，只接受 `prerelease` 标记与 tag 类型一致的 Release（Beta tag 必须 prerelease、正式 tag 必须非 prerelease），按 SemVer 选择高于当前版本的最高版本；同核心正式版优先于 Beta；正式通道 `/releases/latest` 继续拒绝 prerelease，并拒绝误标为正式版的 Beta tag；
- **资产与地址校验**：升级包资产名严格匹配 `Toolbox-<version>.toolboxupdate.zip`，下载地址路径必须与 Release tag 及资产名一致；
- **构建/升级包/运行时**：`build-main.sh` / `build-agent.sh` / `build-app.sh`、`tools/make_update_package.py`、`PanelLauncher` 的版本校验支持 Beta；升级包 manifest 的 `version` / `minVersion`、Info.plist 写入与回滚支持 Beta 版本字符串；
- **界面与本地化**：主设置页版本管理新增 Beta 开关与说明；中英文状态/弹窗文案同步（含“已包含测试版”的最新版提示）；
- **自检**：新增 `beta update channel` 测试（SemVer、非法格式、Beta 列表选择、正式版优先、错误标记拒绝、路径校验），并在更新系统测试中加入 Beta 升级包 apply/rollback；SelfTest 共 36 项；
- **文档**：`docs/RELEASE.md` 补充正式版/Beta 双通道规则与发布校验清单；`docs/UPGRADE-PACKAGE.md` 补充 Beta 版本规则；中英文 README 增加 Beta 测试版下载入口、开关与更新说明。

### Changed

- 版本号 `4.2.0-beta.01`；主 App、内嵌 helper、两份源 `Info.plist` 与英文语言资源同步；
- GitHub Release 以 Pre-release 发布，资产为 `Toolbox-4.2.0-beta.01.toolboxupdate.zip`、`Toolbox-4.2.0-beta.01-macOS-arm64.zip` 与 `SHA256SUMS.txt`；
- **引导说明**：v4.1.0 及更早版本不认识 Beta 版本号、也不会检查 Pre-release，首次进入 Beta 需下载完整 App zip 覆盖安装；从本版本起后续 Beta 更新可在应用内完成。

## 4.1.0 — 2026-12-26

> 正式版：全部修复与安全加固统一收进本版本。

### Fixed

- **更新与回滚**：升级包 apply/rollback 移到后台并防重入；事务日志加入 committed 阶段，提交前崩溃按未提交恢复快照并保留旧回滚点；旧回滚点先备份保留、新回滚点与状态提交成功后才删除；大版本更新清理快照与旧回滚目录，大版本事务恢复不再误用旧回滚目录；核心文件原子替换、版本写入与重签移到流程最后；失败自动恢复时保留原始错误并清理事务日志；回滚后重启失败给出明确手动处理提示；
- **GitHub 自动更新**：下载改为 64KB 缓冲批量写盘并边读边限流，超限立即中止；临时目录交给 importPackage 后台任务清理；严格校验 Release 资产 URL 与重定向；`GitHubRedirectGuard` 状态加锁；检查/下载期间禁用导入升级包、导入插件与回滚；`latest` 请求绕过 CDN 缓存；
- **插件与凭据**：插件 values/secrets 保留、隔离与导出排除；卸载前持久化待清理清单并在下次启动补清，插件目录仍在时不误删密钥；`Keychain.delete` 直接按删除状态判断，不再回读密钥；插件 HTTP URLSession 完成/取消后正确失效；原生插件旧类复用、类名冲突、dlopen handle 与生命周期处理完善；manifest 限额与校验加强；脚本环境白名单、网络特殊地址拦截、`open_path`/`openSettings`/`runShortcut` 结果检查；Paste/Launcher 只读状态保护；插件包与升级包 prepare 移到后台；
- **升级包与迁移**：defaults 迁移白名单统一为 `update.*` / `module.*`；升级包 payload 路径与重复目标校验；升级包支持声明式迁移、插件/资源更新；同 major 单步回滚，v5 大版本不可回滚；
- **闹钟与计时器**：修改时间/星期后重算触发；倒计时使用墙上时钟并跨重启恢复；通知对账进入 syncQueue 并带代次；稍后提醒持久化；过期一次性闹钟开启时顺延，超时丢弃记录已错过提醒；
- **AI 与联网搜索**：配置先校验 baseURL/model 再统一写入；普通响应与网页/资产下载边读边限流，响应长度设上限；非 200 响应读取最多 4KB 错误正文；流式输出落盘/取消与历史预算控制；联网搜索约束与 Markdown 链接过滤；
- **导出与数据**：导出导入经 XPC 来源校验，只复制实际导出的条目并跳过符号链接，zip 加 `-y`，清单不含链接；
- **构建与安装**：`run-app.sh` / `install-apps.sh` 去掉按进程名兜底，只操作 bundle id 匹配进程并保留 `/Applications` 路径兜底；构建脚本、安装回滚与自检加强；README 明确 ad-hoc 仅 identifier 级校验的残余冒充风险及更强隔离方向；
- **审计与自检**：修复 136 组有效问题中的 134 项（R2-06 更新签名按开源决定接受风险；C14-02 复核为 n/a），并完成 C25～C29 多轮复核修复；SelfTest 扩展至 35 项回归（含 SKIP/预览失败/defaults 隔离检查）；
- 版本号 **4.1.0**；主 App、内嵌 helper 与两份 `en.lproj/Localizable.strings` 同步升级；发布完整 App 包、升级包与 `SHA256SUMS.txt`。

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
