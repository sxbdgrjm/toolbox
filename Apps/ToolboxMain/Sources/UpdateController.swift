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

    private let manager: UpdateManager
    private let pluginStore: PluginStore

    init(manager: UpdateManager = UpdateManager(), pluginStore: PluginStore = .shared) {
        self.manager = manager
        self.pluginStore = pluginStore
        self.state = manager.loadState()
    }

    var currentVersion: String { manager.currentVersion }
    var rollbackVersion: String? { state.rollback?.previousVersion }

    func refresh() {
        state = manager.loadState()
    }

    /// 从 GitHub 最新 Release 检查并下载 `.toolboxupdate.zip`，随后进入与其他升级包相同的确认/应用流程。
    func checkGitHubUpdate() {
        guard !isUpdating, !isCheckingGitHub else { return }
        isCheckingGitHub = true
        status = "正在检查 GitHub 更新…"
        let current = currentVersion
        Task { @MainActor [weak self] in
            guard let self else { return }
            var downloadDirectory: URL?
            do {
                guard let update = try await GitHubUpdateService.latest(currentVersion: current) else {
                    self.isCheckingGitHub = false
                    self.status = L10n.format("当前已经是最新版 v%@", current)
                    self.showAlreadyLatestAlert(currentVersion: current)
                    return
                }
                self.status = L10n.format("发现 v%@，正在下载升级包…", update.version.description)
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("toolbox-github-update-\(UUID().uuidString)", isDirectory: true)
                downloadDirectory = directory
                let fileURL = try await GitHubUpdateService.download(update, to: directory)
                self.isCheckingGitHub = false
                self.importPackage(from: fileURL)
            } catch {
                self.isCheckingGitHub = false
                self.status = L10n.format("检查 GitHub 更新失败：%@", error.localizedDescription)
            }
            if let downloadDirectory {
                try? FileManager.default.removeItem(at: downloadDirectory)
            }
        }
    }

    func importPackage(from url: URL) {
        isUpdating = true
        defer {
            isUpdating = false
            pluginStore.clearNativePluginChange()
        }
        do {
            let prepared = try UpdatePackage.prepare(from: url)
            defer { UpdatePackage.cleanup(prepared) }
            let plan = try manager.plan(for: prepared.manifest)
            let choice = confirmInstall(plan)
            guard choice != .cancel else {
                status = L10n.t("已取消更新")
                return
            }
            let newState = try manager.apply(
                prepared,
                installPlugin: { [pluginStore] package in
                    _ = try pluginStore.installPreparedPackage(package, preserveTrust: true)
                },
                removePlugin: { [pluginStore] id in
                    try pluginStore.removeForUpdate(id: id)
                },
                refreshPlugins: { [pluginStore] in
                    pluginStore.load()
                }
            )
            state = newState
            refresh()
            if choice == .andRestart {
                AppRestart.restartHost()
            } else {
                status = L10n.format("已安装 v%@，重启后生效", plan.newVersion)
            }
        } catch {
            status = error.localizedDescription
        }
    }

    func rollback() {
        isUpdating = true
        defer {
            isUpdating = false
            pluginStore.clearNativePluginChange()
        }
        guard let target = rollbackVersion else {
            status = L10n.t("当前没有可回滚的更新")
            return
        }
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
        default: return
        }
        do {
            let newState = try manager.rollback { [pluginStore] in
                pluginStore.load()
            }
            state = newState
            refresh()
            if restart {
                AppRestart.restartHost()
            } else {
                status = L10n.format("已回滚到 v%@，重启后生效", target)
            }
        } catch {
            status = error.localizedDescription
        }
    }

    /// 检查完成后给出明确的“当前已经是最新版”提示，而不只是底部一行小字。
    private func showAlreadyLatestAlert(currentVersion: String) {
        let alert = NSAlert()
        alert.messageText = "当前已经是最新版"
        alert.informativeText = L10n.format("工具箱 v%@ 当前已经是最新版。", currentVersion)
        alert.addButton(withTitle: "好")
        alert.alertStyle = .informational
        alert.runModal()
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
