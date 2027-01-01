import AppKit
import Combine
import Foundation

/// 设置页的版本管理：导入升级包、确认、应用、回滚和重启提示。
@MainActor
final class UpdateController: ObservableObject {
    @Published private(set) var state: UpdateState
    @Published var status = ""
    @Published private(set) var isUpdating = false
    /// 正在请求 GitHub Release / 下载升级包。
    @Published private(set) var isCheckingGitHub = false
    /// 是否在 GitHub 更新检查中包含 `x.y.z-beta.xx` Pre-release 测试版。
    /// 已在 defaults 保存过时以用户选择为准；否则 Beta 版本默认开启，正式版默认关闭。
    @Published private(set) var includeBeta: Bool

    private let manager: UpdateManager
    private let pluginStore: PluginStore
    private let defaults: UserDefaults?

    init(
        manager: UpdateManager = UpdateManager(),
        pluginStore: PluginStore = .shared,
        defaults: UserDefaults? = UserDefaults(suiteName: SharedKeys.suiteName)
    ) {
        self.manager = manager
        self.pluginStore = pluginStore
        self.defaults = defaults
        self.state = manager.loadState()
        // 用 object(forKey:) 区分“从未设置”和“明确关闭”：boolean(forKey:) 在键缺失时返回 false，
        // 会让 Beta 版本首次启动默认关闭。只有保存过布尔值时才覆盖默认值。
        let stored = defaults?.object(forKey: SharedKeys.includeBetaUpdates) as? Bool
        self.includeBeta = stored ?? (SemVer(manager.currentVersion)?.isBeta ?? false)
    }

    var currentVersion: String { manager.currentVersion }
    var rollbackVersion: String? { state.rollback?.previousVersion }
    var isBetaBuild: Bool { SemVer(currentVersion)?.isBeta ?? false }

    func setIncludeBeta(_ enabled: Bool) {
        guard includeBeta != enabled else { return }
        includeBeta = enabled
        defaults?.set(enabled, forKey: SharedKeys.includeBetaUpdates)
        status = enabled ? L10n.t("已开启 Beta 测试版更新") : L10n.t("已关闭 Beta 测试版更新")
        AppLog.info("Update", enabled ? "已开启 Beta 更新通道" : "已关闭 Beta 更新通道")
    }

    func refresh() {
        state = manager.loadState()
    }

    /// 从 GitHub 检查并下载 `.toolboxupdate.zip`，随后进入与其他升级包相同的确认/应用流程。
    /// 开启 `includeBeta` 时同时考虑带 Pre-release 标记的 Beta 版本。
    func checkGitHubUpdate() {
        guard !isUpdating, !isCheckingGitHub else { return }
        isCheckingGitHub = true
        status = "正在检查 GitHub 更新…"
        let current = currentVersion
        let includeBeta = self.includeBeta
        AppLog.info("Update", "开始检查 GitHub 更新（当前 v\(current)，Beta 通道：\(includeBeta ? "开启" : "关闭")）")
        Task { @MainActor [weak self] in
            guard let self else { return }
            var downloadDirectory: URL?
            do {
                let result = try await GitHubUpdateService.checkForUpdate(
                    currentVersion: current,
                    includeBeta: includeBeta
                )
                switch result {
                case .upToDate(let viaFallback):
                    self.isCheckingGitHub = false
                    self.status = L10n.format("当前已经是最新版 v%@", current)
                    AppLog.info("Update", "检查完成：当前 v\(current) 已是最新版（Beta 通道：\(includeBeta ? "开启" : "关闭")，来源：\(viaFallback ? "Release Atom 兜底" : "GitHub API")）")
                    self.showAlreadyLatestAlert(currentVersion: current, includeBeta: includeBeta, viaFallback: viaFallback)
                    return
                case .manualUpdate(let version, let tag, let reason):
                    self.isCheckingGitHub = false
                    self.status = L10n.format("发现新版本 v%@，但 GitHub API 暂时不可用，请打开发布页手动下载", version.description)
                    AppLog.warning("Update", "Release Atom 兜底发现新版本 v\(version)（tag \(tag)），但 GitHub API 不可用：\(reason)")
                    self.showManualUpdateAlert(version: version.description, tag: tag, reason: reason)
                    return
                case .update(let update):
                    self.status = L10n.format("发现 v%@，正在下载升级包…", update.version.description)
                    AppLog.info("Update", "发现新版本 v\(update.version.description)（tag v\(update.tag)，资产 \(update.assetName)）")
                    let directory = FileManager.default.temporaryDirectory
                        .appendingPathComponent("toolbox-github-update-\(UUID().uuidString)", isDirectory: true)
                    downloadDirectory = directory
                    AppLog.info("Update", "开始下载升级包 v\(update.version.description)（\(update.assetName)）")
                    let fileURL = try await GitHubUpdateService.download(update, to: directory)
                    let downloadedBytes = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
                    AppLog.info("Update", "升级包下载完成：\(fileURL.lastPathComponent)（\(downloadedBytes) 字节），准备校验")
                    self.isCheckingGitHub = false
                    // C27-01：临时目录生命周期交给 importPackage 的后台 Task；这里不能再提前删除。
                    self.importPackage(from: fileURL, cleanupDirectory: directory)
                    downloadDirectory = nil
                }
            } catch {
                self.isCheckingGitHub = false
                self.status = L10n.format("检查 GitHub 更新失败：%@", error.localizedDescription)
                AppLog.error("Update", "检查 GitHub 更新失败（\(type(of: error))）：\(error.localizedDescription)")
                // 连接失败/API 异常必须给出可见提示，不能只更新底部状态。
                self.showCheckFailedAlert(error)
            }
            if let downloadDirectory {
                try? FileManager.default.removeItem(at: downloadDirectory)
            }
        }
    }

    func importPackage(from url: URL, cleanupDirectory: URL? = nil) {
        guard !isUpdating, !isCheckingGitHub else {
            // C28-03：提前返回时也要清理调用方交来的临时目录（如 GitHub 下载目录），避免泄漏。
            if let cleanupDirectory { try? FileManager.default.removeItem(at: cleanupDirectory) }
            AppLog.warning("Update", "忽略升级包导入：已有更新任务正在进行")
            return
        }
        isUpdating = true
        status = "正在校验升级包…"
        AppLog.info("Update", "开始校验升级包：\(url.lastPathComponent)")
        Task { @MainActor [weak self] in
            defer {
                if let cleanupDirectory { try? FileManager.default.removeItem(at: cleanupDirectory) }
            }
            guard let self else { return }
            defer {
                self.isUpdating = false
                self.pluginStore.clearNativePluginChange()
            }
            do {
                // C26-15：zip 解压、树检查、SHA-256 与 manifest 解析都放到后台，避免卡住设置窗口。
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try UpdatePackage.prepare(from: url)
                }.value
                defer { UpdatePackage.cleanup(prepared) }
                let plan = try self.manager.plan(for: prepared.manifest)
                AppLog.info("Update", "升级包校验通过：v\(plan.currentVersion) → v\(plan.newVersion)（核心文件 \(plan.fileCount) 个，插件 \(plan.pluginCount) 个，迁移 \(plan.migrationCount) 项）")
                let choice = self.confirmInstall(plan)
                guard choice != .cancel else {
                    self.status = L10n.t("已取消更新")
                    AppLog.info("Update", "已取消安装 v\(plan.newVersion)")
                    return
                }
                // C27-09：真正的写盘 / 跑插件安装 / 多轮重签也放到后台，避免冻结设置窗口。
                self.status = L10n.format("正在安装 v%@ 并重新签名…", plan.newVersion)
                AppLog.info("Update", "开始安装 v\(plan.newVersion)（\(choice == .andRestart ? "安装并重启" : "仅安装")）")
                let manager = self.manager
                let pluginStore = self.pluginStore
                let newState = try await Task.detached(priority: .userInitiated) {
                    try manager.apply(
                        prepared,
                        installPlugin: { package in
                            _ = try pluginStore.installPreparedPackage(package, preserveTrust: true)
                        },
                        removePlugin: { id in
                            try pluginStore.removeForUpdate(id: id)
                        },
                        refreshPlugins: {
                            pluginStore.load()
                        },
                        beginPluginBatch: {
                            pluginStore.beginBatchUpdate()
                        },
                        endPluginBatch: {
                            pluginStore.endBatchUpdate()
                        }
                    )
                }.value
                self.state = newState
                self.refresh()
                AppLog.info("Update", "已安装 v\(plan.newVersion)")
                if choice == .andRestart {
                    self.status = L10n.format("已安装 v%@，正在重启…", plan.newVersion)
                    if !AppRestart.restartHost() {
                        // C27-10：重启失败时不能停留在“正在校验/正在重启”，改为可行动的已安装状态。
                        self.status = L10n.format("已安装 v%@，重启失败；请手动退出后重新打开", plan.newVersion)
                        AppLog.error("Update", "安装 v\(plan.newVersion) 后自动重启失败")
                    }
                } else {
                    self.status = L10n.format("已安装 v%@，重启后生效", plan.newVersion)
                }
            } catch {
                self.status = error.localizedDescription
                AppLog.error("Update", "升级包处理失败（\(type(of: error))）：\(error.localizedDescription)")
            }
        }
    }

    func rollback() {
        // C28-02：后台 apply / GitHub 检查期间禁止并发回滚（rollback 与 apply 会同时操作同一份 App/state/回滚目录）。
        guard !isUpdating, !isCheckingGitHub else { return }
        guard let target = rollbackVersion else {
            status = L10n.t("当前没有可回滚的更新")
            AppLog.info("Update", "忽略回滚：当前没有可回滚的更新")
            return
        }
        // C29-03：确认弹窗期间也占用 isUpdating，避免模态窗口打开期间有异步更新任务启动后并发进入回滚。
        isUpdating = true
        var restart = false
        let alert = NSAlert()
        alert.messageText = L10n.format("回滚到 v%@？", target)
        alert.informativeText = "将恢复该版本的 App、插件和数据。"
        alert.addButton(withTitle: "回滚并重启")
        alert.addButton(withTitle: "仅回滚")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        switch alert.runModal() {
        case .alertFirstButtonReturn: restart = true
        case .alertSecondButtonReturn: restart = false
        default:
            isUpdating = false
            return
        }
        status = L10n.format("正在回滚到 v%@…", target)
        AppLog.info("Update", "开始回滚：v\(currentVersion) → v\(target)")
        let manager = self.manager
        let pluginStore = self.pluginStore
        Task { @MainActor [weak self] in
            defer {
                self?.isUpdating = false
                self?.pluginStore.clearNativePluginChange()
            }
            do {
                // C28-10：回滚涉及插件/迁移恢复与重签，放到后台，避免卡住设置窗口。
                let newState = try await Task.detached(priority: .userInitiated) {
                    try manager.rollback { pluginStore.load() }
                }.value
                guard let self else { return }
                self.state = newState
                self.refresh()
                AppLog.info("Update", "已回滚到 v\(target)")
                if restart {
                    self.status = L10n.format("已回滚到 v%@，正在重启…", target)
                    if !AppRestart.restartHost() {
                        // C28-08：与 C27-10 对齐，回滚后重启失败也要给出可行动的状态。
                        self.status = L10n.format("已回滚到 v%@，重启失败；请手动退出后重新打开", target)
                        AppLog.error("Update", "回滚到 v\(target) 后自动重启失败")
                    }
                } else {
                    self.status = L10n.format("已回滚到 v%@，重启后生效", target)
                }
            } catch {
                self?.status = error.localizedDescription
                AppLog.error("Update", "回滚失败（\(type(of: error))）：\(error.localizedDescription)")
            }
        }
    }

    /// 检查完成后给出明确的“当前已经是最新版”提示，而不只是底部一行小字。
    private func showAlreadyLatestAlert(currentVersion: String, includeBeta: Bool, viaFallback: Bool = false) {
        let alert = NSAlert()
        alert.messageText = "当前已经是最新版"
        var text = includeBeta
            ? L10n.format("工具箱 v%@ 当前已经是最新版（已包含测试版）。", currentVersion)
            : L10n.format("工具箱 v%@ 当前已经是最新版。", currentVersion)
        if viaFallback {
            text += "\n" + L10n.t("GitHub API 暂时不可用，已通过发布页确认版本。")
        }
        alert.informativeText = text
        alert.addButton(withTitle: "好")
        alert.alertStyle = .informational
        alert.runModal()
    }

    /// 检查失败必须弹窗提示；可重试或打开发布页手动下载。
    private func showCheckFailedAlert(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "检查 GitHub 更新失败"
        alert.informativeText = L10n.format("%@\n\n请检查网络连接或代理后重试；也可以打开发布页手动下载升级包。", error.localizedDescription)
        alert.addButton(withTitle: "重试")
        alert.addButton(withTitle: "打开发布页")
        alert.addButton(withTitle: "关闭")
        alert.alertStyle = .warning
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            checkGitHubUpdate()
        case .alertSecondButtonReturn:
            openReleasesPage()
        default:
            break
        }
    }

    /// API 限流/不可达，但发布页显示有更新：明确提示手动下载，不自动下载未经 API 校验的资产。
    private func showManualUpdateAlert(version: String, tag: String, reason: String) {
        let alert = NSAlert()
        alert.messageText = L10n.format("发现新版本 v%@", version)
        alert.informativeText = L10n.format("GitHub API 暂时不可用，无法自动下载升级包。请打开发布页手动下载，或稍后重试。\n\n原因：%@", reason)
        alert.addButton(withTitle: "打开发布页")
        alert.addButton(withTitle: "关闭")
        alert.alertStyle = .informational
        if alert.runModal() == .alertFirstButtonReturn {
            openReleasesPage(tag: tag)
        }
    }

    private func openReleasesPage(tag: String? = nil) {
        let url = tag.flatMap { GitHubUpdateService.releasePageURL(forTag: $0) }
            ?? URL(string: "https://github.com/\(GitHubUpdateService.repository)/releases")
        if let url { NSWorkspace.shared.open(url) }
    }

    private enum InstallChoice {
        case andRestart
        case only
        case cancel
    }

    private func confirmInstall(_ plan: UpdatePlan) -> InstallChoice {
        let alert = NSAlert()
        alert.messageText = L10n.format("安装 v%@？", plan.newVersion)
        var lines = ["v\(plan.currentVersion) → v\(plan.newVersion)"]
        if !plan.notes.isEmpty { lines.append(plan.notes) }
        var counts: [String] = []
        if plan.fileCount > 0 { counts.append("核心文件 \(plan.fileCount)") }
        if plan.pluginCount > 0 { counts.append("插件 \(plan.pluginCount)") }
        if plan.removePluginCount > 0 { counts.append("移除插件 \(plan.removePluginCount)") }
        if plan.migrationCount > 0 { counts.append("数据迁移 \(plan.migrationCount)") }
        if !counts.isEmpty { lines.append(counts.joined(separator: " · ")) }
        lines.append(plan.isMajor ? "不可回滚" : "可回滚到 v\(plan.currentVersion)")
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "安装并重启")
        alert.addButton(withTitle: "仅安装")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = plan.isMajor ? .critical : .warning
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .andRestart
        case .alertSecondButtonReturn: return .only
        default: return .cancel
        }
    }
}
