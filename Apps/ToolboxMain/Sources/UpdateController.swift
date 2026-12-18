import AppKit
import Combine
import Foundation

/// 设置页的版本管理：导入升级包、确认、应用、回滚和重启提示。
@MainActor
final class UpdateController: ObservableObject {
    @Published private(set) var state: UpdateState
    @Published var status = ""
    @Published private(set) var isUpdating = false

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
            guard confirmInstall(prepared.manifest, plan: plan) else {
                status = "已取消更新"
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
            status = "已安装 v\(plan.newVersion)"
            promptRestart(
                title: "更新已安装",
                text: "工具箱已更新到 v\(plan.newVersion)。需要重启才能加载新版本。"
            )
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
            status = "当前没有可回滚的更新"
            return
        }
        let alert = NSAlert()
        alert.messageText = "回滚到 v\(target)？"
        alert.informativeText = "将恢复上一版程序和插件数据。每次更新只能撤回最新一次；本次回滚后不能再继续撤回。"
        alert.addButton(withTitle: "回滚")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            let newState = try manager.rollback { [pluginStore] in
                pluginStore.load()
            }
            state = newState
            refresh()
            status = "已回滚到 v\(target)"
            promptRestart(
                title: "回滚完成",
                text: "工具箱已回滚到 v\(target)。需要重启才能生效。"
            )
        } catch {
            status = error.localizedDescription
        }
    }

    private func confirmInstall(_ manifest: UpdateManifest, plan: UpdatePlan) -> Bool {
        let alert = NSAlert()
        alert.messageText = "安装更新 v\(plan.newVersion)？"
        var lines: [String] = []
        lines.append("当前版本 v\(plan.currentVersion) → v\(plan.newVersion)")
        lines.append("名称：\(plan.name)")
        if !plan.notes.isEmpty { lines.append("说明：\(plan.notes)") }
        if plan.fileCount > 0 { lines.append("核心文件：\(plan.fileCount) 个") }
        if plan.pluginCount > 0 { lines.append("插件包：\(plan.pluginCount) 个") }
        if plan.removePluginCount > 0 { lines.append("移除插件：\(plan.removePluginCount) 个") }
        if plan.migrationCount > 0 { lines.append("数据迁移：\(plan.migrationCount) 项") }
        if plan.isMajor {
            lines.append("⚠ 这是 v\(plan.newVersion) 大更新：安装后不可回滚，并会清除现有回滚点。")
        } else {
            lines.append("小更新：可回滚到 v\(plan.currentVersion)，只保留本次回滚点。")
        }
        lines.append("安装时需要重启工具箱。")
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: plan.isMajor ? "安装大更新" : "安装更新")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = plan.isMajor ? .critical : .warning
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func promptRestart(title: String, text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "现在重启")
        alert.addButton(withTitle: "稍后")
        alert.alertStyle = .informational
        if alert.runModal() == .alertFirstButtonReturn {
            AppRestart.restartHost()
        }
    }
}
