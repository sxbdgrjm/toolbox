import Darwin
import Foundation

struct UpdateHistoryEntry: Codable, Identifiable, Hashable {
    let id: String
    let date: Double
    let action: String
    let version: String
    let previousVersion: String?
    let major: Bool
}

struct UpdateRollbackRecord: Codable, Hashable {
    let previousVersion: String
    let appliedVersion: String
    let appliedAt: Double
    let defaultsKeys: [String]
    let jsonFiles: [String]
    let existedFiles: [String]
    let hadPluginsDirectory: Bool
}

struct UpdateState: Codable {
    var currentVersion: String
    var rollback: UpdateRollbackRecord?
    var history: [UpdateHistoryEntry]

    static func empty(currentVersion: String) -> UpdateState {
        UpdateState(currentVersion: currentVersion, rollback: nil, history: [])
    }
}

struct UpdatePlan: Equatable {
    let currentVersion: String
    let newVersion: String
    let isMajor: Bool
    let notes: String
    let name: String
    let fileCount: Int
    let pluginCount: Int
    let removePluginCount: Int
    let migrationCount: Int

    var rollbackable: Bool { !isMajor }
}

/// C05-01：进行中的更新事务日志；崩溃/断电后下次加载状态时据此恢复快照。
private struct PendingUpdateJournal: Codable {
    let snapshotPath: String
    let hadPluginsDirectory: Bool
    let record: UpdateRollbackRecord
    /// C26-02：提交新回滚点前被挪走的旧回滚目录；恢复旧版时需要换回。
    let oldRollbackBackupPath: String?
    /// C27-02：只有写盘 state 之前的最后一步才置 true；崩溃恢复据此区分“已提交”与“仍在应用”。
    let committed: Bool
    /// C28-07：区分大版本与非大版本事务，避免大版本提交后崩溃时把旧的回滚目录误当成新回滚点。
    let major: Bool?
}

/// 升级应用：校验版本、备份、应用 core/plugin/migration、失败恢复、回滚。
final class UpdateManager {
    let appBundle: URL
    let supportDirectory: URL
    let defaults: UserDefaults?
    let signApp: Bool
    private let fileManager = FileManager.default

    init(
        appBundle: URL = HostPaths.appBundle,
        supportDirectory: URL = UpdateManager.defaultSupportDirectory,
        defaults: UserDefaults? = UserDefaults(suiteName: SharedKeys.suiteName),
        signApp: Bool = true
    ) {
        self.appBundle = appBundle
        self.supportDirectory = supportDirectory
        self.defaults = defaults
        self.signApp = signApp
    }

    static var defaultSupportDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox", isDirectory: true)
    }

    var pluginsDirectory: URL { supportDirectory.appendingPathComponent("plugins", isDirectory: true) }
    var updatesDirectory: URL { supportDirectory.appendingPathComponent("updates", isDirectory: true) }
    var stateURL: URL { updatesDirectory.appendingPathComponent("state.json") }
    var rollbackDirectory: URL { updatesDirectory.appendingPathComponent("rollback", isDirectory: true) }

    var appInfoURL: URL { appBundle.appendingPathComponent("Contents/Info.plist") }
    private var journalURL: URL { updatesDirectory.appendingPathComponent(".pending-update.json") }

    private func writeJournal(
        snapshot: URL,
        record: UpdateRollbackRecord,
        hadPlugins: Bool,
        oldRollbackBackup: URL? = nil,
        committed: Bool = false,
        major: Bool = false
    ) throws {
        try fileManager.createDirectory(at: updatesDirectory, withIntermediateDirectories: true)
        let journal = PendingUpdateJournal(
            snapshotPath: snapshot.path,
            hadPluginsDirectory: hadPlugins,
            record: record,
            oldRollbackBackupPath: oldRollbackBackup?.path,
            committed: committed,
            major: major
        )
        try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)
    }

    private func removeJournal() {
        try? fileManager.removeItem(at: journalURL)
    }

    /// C28-01：更新 apply/rollback 可能在后台线程执行，但插件存储属于主线程上的 ObservableObject。
    /// 已经在主线程时直接执行；否则同步切回主线程（主线程此时在等待后台任务，不会死锁）。
    private func onMain<T>(_ work: () throws -> T) rethrows -> T {
        if Thread.isMainThread { return try work() }
        return try DispatchQueue.main.sync(execute: work)
    }

    /// 启动/加载状态时检查上次更新是否崩溃在提交前；有事务日志且快照仍在则自动恢复并保留日志供排错。
    private func recoverPendingUpdateIfNeeded() {
        guard let data = try? Data(contentsOf: journalURL),
              let journal = try? JSONDecoder().decode(PendingUpdateJournal.self, from: data)
        else { return }
        let current = currentVersion
        var snapshot = URL(fileURLWithPath: journal.snapshotPath, isDirectory: true)

        if journal.committed, current == journal.record.appliedVersion {
            // C27-02：新版本 Info 已写入：只有 journal.committed == true（state 写盘前最后一步）才视为已提交。
            // C28-07：非大版本快照在固定 rollbackDirectory；大版本快照在独立的 .snapshot-* 目录，
            // 旧版本遗留的 rollbackDirectory 不能当作本次大版本的回滚点。
            let isMinorJournal = snapshot.standardizedFileURL.path == rollbackDirectory.standardizedFileURL.path
            let committedSnapshotExists = isMinorJournal && fileManager.fileExists(
                atPath: rollbackDirectory.appendingPathComponent("app").path
            )
            var state = loadStateForApply()
            if state.currentVersion != journal.record.appliedVersion
                || (isMinorJournal && committedSnapshotExists && state.rollback == nil)
                || (!isMinorJournal && state.rollback != nil) {
                state.currentVersion = journal.record.appliedVersion
                state.rollback = committedSnapshotExists ? journal.record : nil
                if !state.history.contains(where: { $0.action == "apply" && $0.version == journal.record.appliedVersion && $0.previousVersion == journal.record.previousVersion }) {
                    state.history.append(UpdateHistoryEntry(
                        id: UUID().uuidString,
                        date: Date().timeIntervalSince1970,
                        action: "apply",
                        version: journal.record.appliedVersion,
                        previousVersion: journal.record.previousVersion,
                        major: !isMinorJournal
                    ))
                    if state.history.count > 100 { state.history.removeFirst(state.history.count - 100) }
                }
                try? saveState(state)
            }
            if !isMinorJournal {
                // 大版本提交成功后崩溃在写 state / 清日志之间：本次快照和上一版遗留的旧回滚目录都应清理。
                try? fileManager.removeItem(at: snapshot)
                if fileManager.fileExists(atPath: rollbackDirectory.path) {
                    try? fileManager.removeItem(at: rollbackDirectory)
                }
            }
            if let old = journal.oldRollbackBackupPath, fileManager.fileExists(atPath: old) {
                try? fileManager.removeItem(at: URL(fileURLWithPath: old, isDirectory: true))
            }
            removeJournal()
            return
        }

        if !fileManager.fileExists(atPath: snapshot.path) {
            // 非大版本在移动快照后、更新日志前崩溃：固定回滚目录仍可能保存完整快照（无论 Info 是否已写成新版）。
            // C28-07：大版本事务的快照绝不会落在 rollbackDirectory，避免误恢复上一版遗留的旧回滚快照。
            let fallback = rollbackDirectory
            if journal.major != true, fileManager.fileExists(atPath: fallback.appendingPathComponent("app").path) {
                snapshot = fallback
            } else {
                // 备份确实缺失：保留日志与日志供人工判断；若本次版本已是上一版（恢复成功后旧坏日志），清掉并提示。
                if current == journal.record.previousVersion, !journal.committed {
                    removeJournal()
                    NSLog("UpdateManager: 清理一条恢复完成后遗留的失效事务日志（快照已不存在）")
                    AppLog.info("Update", "已清理恢复完成后遗留的失效更新事务日志")
                } else {
                    NSLog("UpdateManager: 发现未完成更新事务，但快照缺失")
                    AppLog.error("Update", "发现未完成更新事务但快照缺失，需手动检查")
                }
                return
            }
        }
        do {
            try restoreSnapshot(
                appURL: snapshot.appendingPathComponent("app", isDirectory: true),
                pluginsURL: journal.hadPluginsDirectory ? snapshot.appendingPathComponent("plugins", isDirectory: true) : nil,
                record: journal.record,
                snapshotURL: snapshot
            )
            try? fileManager.removeItem(at: snapshot)
            // C28-11：只有 oldRollbackBackupPath 存在时才需要换回旧回滚点（下面会替换 rollbackDirectory）。
            // 若日志还没有备份旧回滚点（事务早期失败或大版本更新失败），rollbackDirectory 仍是有效的旧回滚点，不能删除。
            if let old = journal.oldRollbackBackupPath, fileManager.fileExists(atPath: old) {
                // 恢复旧版后，把提交前挪走的旧回滚点换回原位（C26-02）。
                try? fileManager.removeItem(at: rollbackDirectory)
                try? fileManager.moveItem(at: URL(fileURLWithPath: old, isDirectory: true), to: rollbackDirectory)
            }
            removeJournal()
            DistributedNotificationCenter.default().postNotificationName(
                Notification.Name(SharedKeys.pluginsChangedNotification), object: nil
            )
            NSLog("UpdateManager: 已从未完成更新事务恢复快照")
            AppLog.warning("Update", "启动时发现未完成更新事务，已恢复旧版本快照")
        } catch {
            NSLog("UpdateManager: 未完成更新事务恢复失败，保留快照与事务日志")
            AppLog.error("Update", "未完成更新事务恢复失败")
        }
    }

    // MARK: - Version / state

    var currentVersion: String {
        infoVersion() ?? "0.0.0"
    }

    private func infoVersion() -> String? {
        guard let data = try? Data(contentsOf: appInfoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let version = plist["CFBundleShortVersionString"] as? String else { return nil }
        return version
    }

    private func infoBuild() -> String? {
        guard let data = try? Data(contentsOf: appInfoURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        if let build = plist["CFBundleVersion"] as? String { return build }
        if let number = plist["CFBundleVersion"] as? NSNumber { return number.stringValue }
        return nil
    }

    // 跨进程和同一进程内的不同实例共用锁。主线程不能阻塞等待后台更新，
    // 因为更新中的插件操作需要同步回到主线程。进程退出会自动释放锁。
    private func acquireTransactionLock() throws -> Int32 {
        try fileManager.createDirectory(at: updatesDirectory, withIntermediateDirectories: true)
        let path = updatesDirectory.appendingPathComponent(".transaction.lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let code = errno
            if code == EINTR { continue }
            close(fd)
            if code == EWOULDBLOCK { throw UpdateError.incompatible(L10n.t("更新或回滚正在进行，请稍后重试")) }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        return fd
    }

    private func recoverBeforeWrite() throws {
        recoverPendingUpdateIfNeeded()
        guard !fileManager.fileExists(atPath: journalURL.path) else {
            throw UpdateError.incompatible(L10n.t("上次更新尚未恢复，已保留备份和事务日志，请检查诊断日志"))
        }
    }

    func loadState() -> UpdateState {
        // 正在写入或目录只读时，只取最近的提交，禁止根据中途的 Info/快照做清理。
        guard let fd = try? acquireTransactionLock() else { return loadStateForApply() }
        defer { close(fd) }
        do { try recoverBeforeWrite() } catch { return loadStateForApply() }
        return reconciledState()
    }

    private func reconciledState() -> UpdateState {
        let info = currentVersion
        var state = UpdateState.empty(currentVersion: info)
        if let data = try? Data(contentsOf: stateURL),
           let decoded = try? JSONDecoder().decode(UpdateState.self, from: data) {
            state = decoded
        }
        var changed = false
        if state.currentVersion != info {
            // 重装 App 或外部改动后，旧回滚点不再可信。
            state.currentVersion = info
            state.rollback = nil
            try? fileManager.removeItem(at: rollbackDirectory)
            changed = true
        }
        if state.rollback != nil,
           !fileManager.fileExists(atPath: rollbackDirectory.appendingPathComponent("app").path) {
            state.rollback = nil
            try? fileManager.removeItem(at: rollbackDirectory)
            changed = true
        }
        if changed { try? saveState(state) }
        return state
    }

    /// 保存更新状态；失败必须由调用方感知（不能再静默当成更新/回滚成功）。
    private func saveState(_ state: UpdateState) throws {
        try fileManager.createDirectory(at: updatesDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(state).write(to: stateURL, options: .atomic)
    }

    func plan(for manifest: UpdateManifest) throws -> UpdatePlan {
        guard let newSemver = manifest.semver else {
            throw UpdateError.invalidManifest("version 必须是 x.y.z 或 x.y.z-beta.xx")
        }
        guard let currentSemver = SemVer(currentVersion) else {
            throw UpdateError.incompatible(L10n.format("当前版本无法识别：%@", currentVersion))
        }
        guard newSemver > currentSemver else {
            if newSemver == currentSemver {
                throw UpdateError.incompatible(L10n.format("已安装 v%@，无需重复更新", currentSemver.description))
            }
            throw UpdateError.incompatible(L10n.format("不能降级：当前 v%@，升级包 v%@", currentSemver.description, newSemver.description))
        }
        if let min = manifest.minVersion, let minSemver = SemVer(min), currentSemver < minSemver {
            throw UpdateError.incompatible(L10n.format("升级包需要 v%@ 或更高版本，当前 v%@", minSemver.description, currentSemver.description))
        }
        let isMajor = newSemver.major > currentSemver.major
        return UpdatePlan(
            currentVersion: currentSemver.description,
            newVersion: newSemver.description,
            isMajor: isMajor,
            notes: manifest.notes ?? "",
            name: manifest.name,
            fileCount: manifest.files?.count ?? 0,
            pluginCount: manifest.plugins?.count ?? 0,
            removePluginCount: manifest.removePlugins?.count ?? 0,
            migrationCount: manifest.migrations?.count ?? 0
        )
    }

    // MARK: - Apply

    @discardableResult
    func apply(
        _ prepared: PreparedUpdatePackage,
        installPlugin: (PreparedPluginPackage) throws -> Void,
        removePlugin: (String) throws -> Void,
        refreshPlugins: () -> Void = {},
        beginPluginBatch: (() -> Void)? = nil,
        endPluginBatch: (() -> Void)? = nil
    ) throws -> UpdateState {
        let fd = try acquireTransactionLock()
        defer { close(fd) }
        try recoverBeforeWrite()
        let manifest = prepared.manifest
        let plan = try plan(for: manifest)
        // 直接传入 PreparedUpdatePackage 的调用方也必须在改动文件前通过校验。
        for migration in manifest.migrations ?? [] { try UpdatePackage.validate(migration) }
        AppLog.info("Update", "开始应用升级：v\(plan.currentVersion) → v\(plan.newVersion)（\(plan.isMajor ? "大版本，不可回滚" : "可回滚")）")

        // 先把所有插件包解压校验，避免改到一半才发现坏包。
        var pluginPackages: [PreparedPluginPackage] = []
        do {
            for spec in manifest.plugins ?? [] {
                let url = prepared.contentRoot.appendingPathComponent(spec.source)
                let package = try PluginPackage.prepare(from: url)
                pluginPackages.append(package)
            }
        } catch {
            for package in pluginPackages { PluginPackage.cleanup(package) }
            throw UpdateError.applyFailed(L10n.format("插件包准备失败：%@", error.localizedDescription))
        }
        defer { for package in pluginPackages { PluginPackage.cleanup(package) } }

        // 批量提交期间挂起插件跨进程广播：全部核心/插件/迁移写完后才让 Agent 刷新（C05-02）。
        onMain { beginPluginBatch?() }
        defer { onMain { endPluginBatch?() } }

        let snapshot = updatesDirectory.appendingPathComponent(".snapshot-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: updatesDirectory, withIntermediateDirectories: true)
        let hadPlugins = fileManager.fileExists(atPath: pluginsDirectory.path)
        let record: UpdateRollbackRecord
        do {
            try fileManager.createDirectory(at: snapshot, withIntermediateDirectories: true)
            try fileManager.copyItem(at: appBundle, to: snapshot.appendingPathComponent("app", isDirectory: true))
            if hadPlugins {
                try fileManager.copyItem(at: pluginsDirectory, to: snapshot.appendingPathComponent("plugins", isDirectory: true))
            }
            let migrationSnapshot = try snapshotMigrations(
                manifest,
                updatedPluginIDs: pluginPackages.map(\.manifest.id),
                into: snapshot
            )
            record = UpdateRollbackRecord(
                previousVersion: plan.currentVersion,
                appliedVersion: plan.newVersion,
                appliedAt: Date().timeIntervalSince1970,
                defaultsKeys: migrationSnapshot.defaultsKeys,
                jsonFiles: migrationSnapshot.jsonFiles,
                existedFiles: migrationSnapshot.existedFiles,
                hadPluginsDirectory: hadPlugins
            )
        } catch {
            // 快照尚未开始修改现网文件，可以直接清理。
            try? fileManager.removeItem(at: snapshot)
            throw UpdateError.applyFailed(L10n.format("更新前备份失败：%@", error.localizedDescription))
        }

        var recoveryRoot = snapshot
        var oldRollbackBackup: URL?
        do {
            try writeJournal(snapshot: snapshot, record: record, hadPlugins: hadPlugins, committed: false, major: plan.isMajor)
            try applyCoreFiles(manifest, contentRoot: prepared.contentRoot)

            for (index, package) in pluginPackages.enumerated() {
                let spec = (manifest.plugins ?? [])[index]
                let target = prepared.contentRoot.appendingPathComponent(spec.source)
                guard fileManager.fileExists(atPath: target.path) else {
                    throw UpdateError.applyFailed(L10n.format("插件源文件消失：%@", spec.source))
                }
                try onMain { try installPlugin(package) }
            }
            for id in manifest.removePlugins ?? [] {
                try onMain { try removePlugin(id) }
            }
            try applyMigrations(manifest)
            onMain { refreshPlugins() }

            let isMajor = plan.isMajor
            var state = loadStateForApply()
            state.currentVersion = plan.newVersion
            state.rollback = isMajor ? nil : record
            state.history.append(
                UpdateHistoryEntry(
                    id: UUID().uuidString,
                    date: Date().timeIntervalSince1970,
                    action: "apply",
                    version: plan.newVersion,
                    previousVersion: plan.currentVersion,
                    major: isMajor
                )
            )
            if state.history.count > 100 { state.history.removeFirst(state.history.count - 100) }

            if !isMajor {
                // 先把旧回滚点改名保留，再移动新快照；旧备份在提交成功后才删除（C26-02）。
                if fileManager.fileExists(atPath: rollbackDirectory.path) {
                    let backup = updatesDirectory.appendingPathComponent(".rollback-old-\(UUID().uuidString)", isDirectory: true)
                    do { try fileManager.moveItem(at: rollbackDirectory, to: backup) }
                    catch { throw UpdateError.applyFailed(L10n.format("备份旧回滚点失败：%@", error.localizedDescription)) }
                    oldRollbackBackup = backup
                }
                try writeJournal(snapshot: snapshot, record: record, hadPlugins: hadPlugins, oldRollbackBackup: oldRollbackBackup, committed: false, major: isMajor)
                try fileManager.moveItem(at: snapshot, to: rollbackDirectory)
                recoveryRoot = rollbackDirectory
                try writeJournal(snapshot: rollbackDirectory, record: record, hadPlugins: hadPlugins, oldRollbackBackup: oldRollbackBackup, committed: false, major: isMajor)
            } else {
                try writeJournal(snapshot: snapshot, record: record, hadPlugins: hadPlugins, committed: false, major: isMajor)
            }

            // C27-02：版本写入 + 重签必须放在最后（插件/迁移/快照就位后）；
            // 在写 state 之前才把 journal 标 committed，崩溃在提交前会恢复旧快照而不是误判成功。
            try patchInfoVersion(plan.newVersion, build: manifest.build, semver: manifest.semver!)
            if signApp { try signAndVerify() }
            try writeJournal(snapshot: recoveryRoot, record: record, hadPlugins: hadPlugins, oldRollbackBackup: oldRollbackBackup, committed: true, major: isMajor)
            try saveState(state)

            if isMajor {
                // C28-06：大版本成功后同时清理本次快照与上一版遗留的固定回滚目录。
                try? fileManager.removeItem(at: snapshot)
                if fileManager.fileExists(atPath: rollbackDirectory.path) {
                    try? fileManager.removeItem(at: rollbackDirectory)
                }
            } else if let oldRollbackBackup, fileManager.fileExists(atPath: oldRollbackBackup.path) {
                do { try fileManager.removeItem(at: oldRollbackBackup) }
                catch {
                    NSLog("UpdateManager: 清理旧回滚备份失败")
                    AppLog.warning("Update", "清理旧回滚备份失败")
                }
            }
            removeJournal()
            AppLog.info("Update", "升级应用成功：当前版本 v\(state.currentVersion)")
            return state
        } catch {
            let original = error
            let originalMessage = (original as? UpdateError)?.localizedDescription ?? original.localizedDescription
            var recoveryFailure: Error?
            do {
                try restoreSnapshot(
                    appURL: recoveryRoot.appendingPathComponent("app", isDirectory: true),
                    pluginsURL: hadPlugins ? recoveryRoot.appendingPathComponent("plugins", isDirectory: true) : nil,
                    record: record,
                    snapshotURL: recoveryRoot
                )
            } catch {
                recoveryFailure = error
            }

            if let recoveryError = recoveryFailure {
                // 恢复失败：保留快照和明确路径，绝不再无条件删除最后一份备份；更新事务日志指向实际保留位置。
                try? writeJournal(snapshot: recoveryRoot, record: record, hadPlugins: hadPlugins, oldRollbackBackup: oldRollbackBackup, committed: false, major: plan.isMajor)
                let recoveryMessage = (recoveryError as? UpdateError)?.localizedDescription ?? recoveryError.localizedDescription
                AppLog.error("Update", "升级失败且自动恢复未完成")
                throw UpdateError.applyFailed(
                    L10n.format("更新失败，且自动恢复未完成。原始错误：%@；恢复错误：%@。备份保留在 %@", originalMessage, recoveryMessage, recoveryRoot.path)
                )
            }

            // 恢复成功：先清理快照与事务日志，再把原始错误原样抛出（C25-01：不能把这些 throw 放进会被自己 catch 的 do 块）。
            AppLog.error("Update", "升级应用失败")
            AppLog.warning("Update", "已自动恢复旧版本 v\(record.previousVersion)，更新事务已回滚")
            onMain { refreshPlugins() }
            removeJournal()
            try? fileManager.removeItem(at: recoveryRoot)
            if recoveryRoot != snapshot { try? fileManager.removeItem(at: snapshot) }
            if let oldRollbackBackup, fileManager.fileExists(atPath: oldRollbackBackup.path) {
                try? fileManager.removeItem(at: rollbackDirectory)
                try? fileManager.moveItem(at: oldRollbackBackup, to: rollbackDirectory)
            }
            if let updateError = original as? UpdateError { throw updateError }
            throw UpdateError.applyFailed(originalMessage)
        }
    }

    private func loadStateForApply() -> UpdateState {
        if let data = try? Data(contentsOf: stateURL),
           let state = try? JSONDecoder().decode(UpdateState.self, from: data) {
            return state
        }
        return UpdateState.empty(currentVersion: currentVersion)
    }

    private func applyCoreFiles(_ manifest: UpdateManifest, contentRoot: URL) throws {
        for spec in manifest.files ?? [] {
            let source = contentRoot.appendingPathComponent(spec.source).standardizedFileURL
            let target = appBundle.appendingPathComponent(spec.target).standardizedFileURL
            let root = appBundle.standardizedFileURL.path
            guard target.path.hasPrefix(root + "/") else {
                throw UpdateError.applyFailed(L10n.format("目标越界：%@", spec.target))
            }
            let parent = target.deletingLastPathComponent()
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            let temp = parent.appendingPathComponent(".update-\(UUID().uuidString)")
            try? fileManager.removeItem(at: temp)
            try fileManager.copyItem(at: source, to: temp)
            let executable = spec.executable == true
                || spec.target.contains("/Contents/MacOS/")
                || spec.target.hasSuffix(".dylib")
            try fileManager.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: temp.path)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: target.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { throw UpdateError.applyFailed(L10n.format("目标不是文件：%@", spec.target)) }
                // 原子替换：不再先删除旧文件再移动新文件，避免崩溃/断电时永久缺文件。
                _ = try fileManager.replaceItemAt(target, withItemAt: temp, backupItemName: nil, options: [])
            } else {
                try fileManager.moveItem(at: temp, to: target)
            }
        }
    }

    private func patchInfoVersion(_ version: String, build: Int?, semver: SemVer) throws {
        // 构建号统一为点分版本（与 build 脚本一致），避免 major*10000+... 在 minor/patch >99 时碰撞。
        let buildString = version
        _ = build
        // 只改主 App。helper 的 Info.plist 只随 Agent 更新包 payload 一起变化：
        // ad-hoc 签名下改 helper Info 会改它的 cdhash，导致辅助功能 TCC 授权静默失效。
        let url = appInfoURL
        guard fileManager.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UpdateError.applyFailed(L10n.format("Info.plist 无法解析：%@", url.path))
        }
        plist["CFBundleShortVersionString"] = version
        plist["CFBundleVersion"] = buildString
        let output = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try output.write(to: url, options: .atomic)
    }

    // MARK: - Migrations

    private struct MigrationSnapshot {
        let defaultsKeys: [String]
        let jsonFiles: [String]
        let existedFiles: [String]
    }

    private func migrationFiles(_ manifest: UpdateManifest) -> (defaultsKeys: [String], jsonFiles: [String]) {
        var keys: [String] = []
        var files: [String] = []
        for migration in manifest.migrations ?? [] {
            switch migration.target {
            case .defaults:
                for candidate in [migration.key, migration.from, migration.to] {
                    if let candidate, !candidate.isEmpty, !keys.contains(candidate) { keys.append(candidate) }
                }
            case .json:
                if let file = migration.file, !files.contains(file) { files.append(file) }
            }
        }
        return (keys, files)
    }

    private func migrationFileURL(_ relative: String) throws -> URL {
        guard UpdatePackage.isSafeRelative(relative) else {
            throw UpdateError.invalidManifest(L10n.format("迁移文件路径不安全：%@", relative))
        }
        let url = supportDirectory.appendingPathComponent(relative).standardizedFileURL
        guard url.path.hasPrefix(supportDirectory.standardizedFileURL.path + "/") else {
            throw UpdateError.invalidManifest(L10n.format("迁移文件路径越界：%@", relative))
        }
        return url
    }

    private func snapshotMigrations(
        _ manifest: UpdateManifest,
        updatedPluginIDs: [String],
        into snapshot: URL
    ) throws -> MigrationSnapshot {
        let (migrationKeys, files) = migrationFiles(manifest)
        var keys = migrationKeys
        var affectedPluginIDs = manifest.removePlugins ?? []
        for id in updatedPluginIDs where !affectedPluginIDs.contains(id) { affectedPluginIDs.append(id) }
        for id in affectedPluginIDs {
            for suffix in ["enabled", "pinned", "lastUsedAt", "trusted"] {
                let key = "plugin.\(id).\(suffix)"
                if !keys.contains(key) { keys.append(key) }
            }
        }
        let base = snapshot.appendingPathComponent("migrations", isDirectory: true)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)

        var present: [String] = []
        var values: [String: Any] = [:]
        for key in keys {
            if let value = defaults?.object(forKey: key) {
                present.append(key)
                values[key] = value
            }
        }
        let plist: [String: Any] = ["present": present, "values": values]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try data.write(to: base.appendingPathComponent("defaults.plist"), options: .atomic)

        var existed: [String] = []
        for file in files {
            let source = try migrationFileURL(file)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            existed.append(file)
            let destination = base.appendingPathComponent("files", isDirectory: true)
                .appendingPathComponent(file)
            try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fileManager.copyItem(at: source, to: destination)
        }
        return MigrationSnapshot(defaultsKeys: keys, jsonFiles: files, existedFiles: existed)
    }

    private func applyMigrations(_ manifest: UpdateManifest) throws {
        for migration in manifest.migrations ?? [] {
            switch migration.target {
            case .defaults:
                try applyDefaultsMigration(migration)
            case .json:
                try applyJSONMigration(migration)
            }
        }
    }

    // C26-01：白名单统一由 UpdatePackage.isAllowedDefaultsKey 提供，校验与执行不再分叉。
    private static func isAllowedDefaultsKey(_ key: String) -> Bool {
        UpdatePackage.isAllowedDefaultsKey(key)
    }

    private func applyDefaultsMigration(_ migration: UpdateMigration) throws {
        switch migration.op {
        case .set:
            guard let key = migration.key, let value = migration.value else {
                throw UpdateError.invalidManifest("defaults set 缺少参数")
            }
            guard Self.isAllowedDefaultsKey(key) else {
                throw UpdateError.invalidManifest(L10n.format("defaults 迁移不允许写该键：%@", key))
            }
            let object = value.anyValue
            guard PropertyListSerialization.propertyList(object, isValidFor: .binary) else {
                throw UpdateError.invalidManifest(L10n.t("defaults set 含有不支持的属性列表值"))
            }
            defaults?.set(object, forKey: key)
        case .remove:
            guard let key = migration.key else { throw UpdateError.invalidManifest("defaults remove 缺少 key") }
            guard Self.isAllowedDefaultsKey(key) else {
                throw UpdateError.invalidManifest(L10n.format("defaults 迁移不允许操作该键：%@", key))
            }
            defaults?.removeObject(forKey: key)
        case .rename:
            guard let from = migration.from, let to = migration.to else {
                throw UpdateError.invalidManifest("defaults rename 缺少参数")
            }
            guard Self.isAllowedDefaultsKey(from), Self.isAllowedDefaultsKey(to) else {
                throw UpdateError.invalidManifest(L10n.t("defaults 迁移不允许操作安全相关键"))
            }
            guard from != to else {
                throw UpdateError.invalidManifest(L10n.format("defaults rename 的源与目标不能相同：%@", from))
            }
            if let value = defaults?.object(forKey: from) {
                defaults?.set(value, forKey: to)
                defaults?.removeObject(forKey: from)
            }
        }
    }

    /// C14-03：JSON 迁移路径必须是非空点分路径，不允许空段 / 空串导致“成功但无效果”。
    private static func jsonPathParts(_ raw: String?, field: String) throws -> [String] {
        guard let raw, !raw.isEmpty else {
            throw UpdateError.invalidManifest(L10n.format("json %@ 缺少 path", field))
        }
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy({ !$0.isEmpty }) else {
            throw UpdateError.invalidManifest(L10n.format("json %@ 路径非法：%@", field, raw))
        }
        return parts
    }

    private func applyJSONMigration(_ migration: UpdateMigration) throws {
        guard let file = migration.file else { throw UpdateError.invalidManifest("缺少迁移文件") }
        let url = try migrationFileURL(file)
        var root: [String: Any] = [:]
        if fileManager.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw UpdateError.applyFailed(L10n.format("%@ 不是 JSON 对象", file))
            }
            root = object
        } else if migration.op != .set {
            throw UpdateError.applyFailed(L10n.format("迁移文件不存在：%@", file))
        }

        switch migration.op {
        case .set:
            guard let value = migration.value else { throw UpdateError.invalidManifest("json set 缺少参数") }
            let path = try Self.jsonPathParts(migration.path, field: "set")
            root = try Self.setJSON(root, path: path, value: value.anyValue)
        case .remove:
            let path = try Self.jsonPathParts(migration.path, field: "remove")
            root = Self.removeJSON(root, path: path)
        case .rename:
            guard let to = migration.to else { throw UpdateError.invalidManifest("json rename 缺少参数") }
            let fromParts = try Self.jsonPathParts(migration.from, field: "rename.from")
            let toParts = try Self.jsonPathParts(to, field: "rename.to")
            guard !UpdatePackage.jsonPathsOverlap(fromParts, toParts) else {
                throw UpdateError.invalidManifest(L10n.format("json rename 的源与目标路径重叠：%@ → %@", fromParts.joined(separator: "."), toParts.joined(separator: ".")))
            }
            guard let value = Self.valueJSON(root, path: fromParts) else {
                throw UpdateError.applyFailed(L10n.format("json rename 源路径不存在：%@", fromParts.joined(separator: ".")))
            }
            root = try Self.setJSON(root, path: toParts, value: value)
            root = Self.removeJSON(root, path: fromParts)
        }

        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: url, options: .atomic)
    }

    private static func valueJSON(_ root: [String: Any], path: [String]) -> Any? {
        guard let first = path.first else { return nil }
        if path.count == 1 { return root[first] }
        guard let child = root[first] as? [String: Any] else { return nil }
        return valueJSON(child, path: Array(path.dropFirst()))
    }

    private static func setJSON(_ root: [String: Any], path: [String], value: Any) throws -> [String: Any] {
        guard let first = path.first else { return root }
        var result = root
        if path.count == 1 {
            result[first] = value
        } else {
            // 仅对缺失的中间节点建对象。不能把原始数组、标量或 null 当作空对象。
            let child: [String: Any]
            if let existing = result[first] {
                guard let object = existing as? [String: Any] else {
                    throw UpdateError.applyFailed(L10n.format("JSON 迁移路径 %@ 的中间节点 %@ 不是对象", path.joined(separator: "."), first))
                }
                child = object
            } else {
                child = [:]
            }
            result[first] = try setJSON(child, path: Array(path.dropFirst()), value: value)
        }
        return result
    }

    private static func removeJSON(_ root: [String: Any], path: [String]) -> [String: Any] {
        guard let first = path.first else { return root }
        var result = root
        if path.count == 1 {
            result.removeValue(forKey: first)
        } else if let child = result[first] as? [String: Any] {
            result[first] = removeJSON(child, path: Array(path.dropFirst()))
        }
        return result
    }

    // MARK: - Rollback

    @discardableResult
    func rollback(refreshPlugins: () -> Void = {}) throws -> UpdateState {
        let fd = try acquireTransactionLock()
        defer { close(fd) }
        try recoverBeforeWrite()
        let state = reconciledState()
        guard let record = state.rollback else { throw UpdateError.noRollback }
        guard let currentSemver = SemVer(currentVersion),
              let previousSemver = SemVer(record.previousVersion),
              let appliedSemver = SemVer(record.appliedVersion) else {
            throw UpdateError.rollbackFailed("版本记录损坏")
        }
        guard state.currentVersion == record.appliedVersion,
              currentSemver.major == previousSemver.major,
              appliedSemver.major == previousSemver.major else {
            throw UpdateError.rollbackFailed("该更新属于大版本变更，不能回滚")
        }
        let snapshotApp = rollbackDirectory.appendingPathComponent("app", isDirectory: true)
        guard fileManager.fileExists(atPath: snapshotApp.path) else { throw UpdateError.noRollback }
        AppLog.info("Update", "开始执行回滚：v\(record.appliedVersion) → v\(record.previousVersion)")

        // 01/02：先做完整预检，任何快照缺失都在修改现网数据前失败；再暂存当前状态用于失败撤销。
        let identity = try rollbackIdentity(at: appBundle)
        try preflightRollback(record: record, identity: identity)
        let undoDirectory: URL
        do {
            undoDirectory = try captureRollbackUndo(record: record)
        } catch {
            throw UpdateError.rollbackFailed(L10n.format("无法暂存回滚前状态，已中止回滚：%@", error.localizedDescription))
        }

        do {
            // 先恢复插件与迁移，最后替换 App bundle；任一步失败由 undo 恢复回滚前状态。
            try restorePlugins(from: rollbackDirectory.appendingPathComponent("plugins", isDirectory: true), record: record)
            try restoreMigrations(record, from: rollbackDirectory)
            try restoreAppBundle(from: snapshotApp)
            if signApp { try signAndVerify() }
            try verifyRollbackApp(appBundle, identity: identity, version: record.previousVersion)

            var updated = state
            updated.currentVersion = record.previousVersion
            updated.rollback = nil
            updated.history.append(
                UpdateHistoryEntry(
                    id: UUID().uuidString,
                    date: Date().timeIntervalSince1970,
                    action: "rollback",
                    version: record.previousVersion,
                    previousVersion: record.appliedVersion,
                    major: false
                )
            )
            if updated.history.count > 100 { updated.history.removeFirst(updated.history.count - 100) }
            // 先持久化新状态，成功后才清理回滚目录/撤销暂存；保存失败时保留备份与旧状态。
            try saveState(updated)
            // 只有提交成功才发布旧版插件，保存失败撤销时缓存仍和回滚前一致。
            onMain { refreshPlugins() }
            do {
                try fileManager.removeItem(at: rollbackDirectory)
            } catch {
                NSLog("UpdateManager: 回滚成功但清理旧备份失败（保留供下次清理）")
                AppLog.warning("Update", "回滚成功但清理旧备份失败")
            }
            try? fileManager.removeItem(at: undoDirectory)
            AppLog.info("Update", "回滚应用成功：当前版本 v\(updated.currentVersion)")
            return updated
        } catch {
            AppLog.error("Update", "回滚应用失败，开始撤销到回滚前状态")
            var undoFailure: String?
            do {
                try restoreRollbackUndo(undoDirectory, record: record)
            } catch {
                undoFailure = error.localizedDescription
            }
            if undoFailure == nil { try? fileManager.removeItem(at: undoDirectory) }
            let detail = undoFailure.map { L10n.format("；撤销回滚前状态也失败：%@（暂存保留在 %@）", $0, undoDirectory.path) } ?? L10n.t("；已恢复回滚前状态，可重试")
            throw UpdateError.rollbackFailed(error.localizedDescription + detail)
        }
    }

    private struct RollbackIdentity: Equatable {
        let identifier: String
        let executable: String?
    }

    private func rollbackIdentity(at bundle: URL, expectedVersion: String? = nil) throws -> RollbackIdentity {
        let url = bundle.appendingPathComponent("Contents/Info.plist")
        guard let data = try? Data(contentsOf: url),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else {
            throw UpdateError.rollbackFailed(L10n.t("无法读取 App 标识"))
        }
        if let expectedVersion, info["CFBundleShortVersionString"] as? String != expectedVersion {
            throw UpdateError.rollbackFailed(L10n.format("App 快照版本与回滚记录 v%@ 不一致", expectedVersion))
        }
        let executable = info["CFBundleExecutable"] as? String
        if let executable {
            let binary = bundle.appendingPathComponent("Contents/MacOS").appendingPathComponent(executable)
            guard !executable.isEmpty, !executable.contains("/"), fileManager.isExecutableFile(atPath: binary.path),
                  (try? binary.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                throw UpdateError.rollbackFailed(L10n.t("App 可执行文件缺失或不可执行"))
            }
        } else if id == "local.toolbox.main" {
            throw UpdateError.rollbackFailed(L10n.t("App 缺少可执行文件声明"))
        }
        return RollbackIdentity(identifier: id, executable: executable)
    }

    private func verifyRollbackApp(_ bundle: URL, identity: RollbackIdentity, version: String) throws {
        guard try rollbackIdentity(at: bundle, expectedVersion: version) == identity else {
            throw UpdateError.rollbackFailed(L10n.t("App 快照的标识或可执行文件不匹配"))
        }
    }

    private func preflightRollback(record: UpdateRollbackRecord, identity: RollbackIdentity) throws {
        let snapshotApp = rollbackDirectory.appendingPathComponent("app", isDirectory: true)
        try verifyRollbackApp(snapshotApp, identity: identity, version: record.previousVersion)
        let pluginsSnapshot = rollbackDirectory.appendingPathComponent("plugins", isDirectory: true)
        if record.hadPluginsDirectory, !fileManager.fileExists(atPath: pluginsSnapshot.path) {
            throw UpdateError.rollbackFailed(L10n.t("插件备份缺失，已中止回滚"))
        }
        if !record.defaultsKeys.isEmpty {
            let plistURL = rollbackDirectory.appendingPathComponent("migrations/defaults.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  plist["values"] is [String: Any] else {
                throw UpdateError.rollbackFailed(L10n.t("迁移的 defaults 快照缺失，已中止回滚并保留现网数据"))
            }
        }
        for file in record.jsonFiles where record.existedFiles.contains(file) {
            let snapshot = rollbackDirectory.appendingPathComponent("migrations/files").appendingPathComponent(file)
            guard fileManager.fileExists(atPath: snapshot.path) else {
                throw UpdateError.rollbackFailed(L10n.format("迁移文件快照缺失：%@，已中止回滚并保留现网数据", file))
            }
        }
    }

    /// 暂存回滚前完整的 App / 插件 / 迁移数据；回滚中途失败时用这份副本恢复现网（02）。
    private func captureRollbackUndo(record: UpdateRollbackRecord) throws -> URL {
        let dir = updatesDirectory.appendingPathComponent(".rollback-undo-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        do {
            try fileManager.copyItem(at: appBundle, to: dir.appendingPathComponent("app", isDirectory: true))
            let currentPlugins = dir.appendingPathComponent("plugins", isDirectory: true)
            if fileManager.fileExists(atPath: pluginsDirectory.path) {
                try fileManager.copyItem(at: pluginsDirectory, to: currentPlugins)
            } else {
                try Data("absent".utf8).write(to: dir.appendingPathComponent("plugins-absent"))
            }
            // 当前 defaults 值
            var present: [String] = []
            var values: [String: Any] = [:]
            for key in record.defaultsKeys {
                if let value = defaults?.object(forKey: key) {
                    present.append(key)
                    values[key] = value
                }
            }
            let plist = try PropertyListSerialization.data(fromPropertyList: ["present": present, "values": values], format: .binary, options: 0)
            try plist.write(to: dir.appendingPathComponent("defaults.plist"), options: .atomic)
            // 当前 JSON 文件
            let jsonRoot = dir.appendingPathComponent("json", isDirectory: true)
            var currentFiles: [String] = []
            for file in record.jsonFiles {
                let url = try migrationFileURL(file)
                if fileManager.fileExists(atPath: url.path) {
                    let destination = jsonRoot.appendingPathComponent(file)
                    try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fileManager.copyItem(at: url, to: destination)
                    currentFiles.append(file)
                }
            }
            let manifest = try JSONEncoder().encode(currentFiles)
            try manifest.write(to: dir.appendingPathComponent("json-manifest.json"), options: .atomic)
            return dir
        } catch {
            try? fileManager.removeItem(at: dir)
            throw error
        }
    }

    /// 撤销一次未提交成功的回滚：恢复 App / 插件 / defaults / JSON 到回滚前（02）。
    /// 任何撤销副本缺失都必须报失败，不能静默跳过或误删现网数据。
    private func restoreRollbackUndo(_ dir: URL, record: UpdateRollbackRecord) throws {
        var failures: [String] = []
        let undoApp = dir.appendingPathComponent("app", isDirectory: true)
        if fileManager.fileExists(atPath: undoApp.path) {
            do { try restoreAppBundle(from: undoApp) } catch { failures.append("App：\(error.localizedDescription)") }
        } else {
            failures.append(L10n.t("App：撤销快照缺失"))
        }
        let undoPlugins = dir.appendingPathComponent("plugins", isDirectory: true)
        if fileManager.fileExists(atPath: undoPlugins.path) {
            do { try replaceDirectory(at: pluginsDirectory, with: undoPlugins) } catch { failures.append(L10n.format("插件：%@", error.localizedDescription)) }
        } else if fileManager.fileExists(atPath: dir.appendingPathComponent("plugins-absent").path) {
            if fileManager.fileExists(atPath: pluginsDirectory.path) {
                do { try fileManager.removeItem(at: pluginsDirectory) } catch { failures.append(L10n.format("插件清理：%@", error.localizedDescription)) }
            }
        } else {
            failures.append(L10n.t("插件：撤销快照缺失"))
        }
        // defaults 恢复为回滚前值
        if let data = try? Data(contentsOf: dir.appendingPathComponent("defaults.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
            let present = Set((plist["present"] as? [String]) ?? [])
            let values = (plist["values"] as? [String: Any]) ?? [:]
            for key in record.defaultsKeys {
                if present.contains(key), let value = values[key] { defaults?.set(value, forKey: key) }
                else { defaults?.removeObject(forKey: key) }
            }
        } else if !record.defaultsKeys.isEmpty {
            failures.append(L10n.t("defaults：撤销快照缺失"))
        }
        // JSON 恢复：撤销清单读不出来时必须中止该阶段，不能把“未知”当成“原本不存在”去删文件。
        if !record.jsonFiles.isEmpty {
            do {
                let manifestData = try Data(contentsOf: dir.appendingPathComponent("json-manifest.json"))
                let currentFiles = try JSONDecoder().decode([String].self, from: manifestData)
                for file in record.jsonFiles {
                    do {
                        let target = try migrationFileURL(file)
                        if currentFiles.contains(file) {
                            let staged = dir.appendingPathComponent("json").appendingPathComponent(file)
                            guard fileManager.fileExists(atPath: staged.path) else {
                                failures.append(L10n.format("%@：撤销快照缺失", file)); continue
                            }
                            try atomicReplaceCopy(staged: staged, target: target)
                        } else if fileManager.fileExists(atPath: target.path) {
                            try fileManager.removeItem(at: target)
                        }
                    } catch {
                        failures.append("\(file)：\(error.localizedDescription)")
                    }
                }
            } catch {
                failures.append(L10n.format("JSON：撤销清单缺失（%@）", error.localizedDescription))
            }
        }
        if !failures.isEmpty { throw UpdateError.rollbackFailed(failures.joined(separator: "；")) }
    }

    /// 先复制源目录到临时目录，再用目录改名切换；失败时可恢复原目录。
    private func replaceDirectory(at target: URL, with source: URL) throws {
        let parent = target.deletingLastPathComponent()
        let temp = parent.appendingPathComponent(".dir-restore-\(UUID().uuidString)")
        let old = parent.appendingPathComponent(".dir-old-\(UUID().uuidString)")
        try? fileManager.removeItem(at: temp)
        try? fileManager.removeItem(at: old)
        try fileManager.copyItem(at: source, to: temp)
        let existed = fileManager.fileExists(atPath: target.path)
        do {
            if existed { try fileManager.moveItem(at: target, to: old) }
            try fileManager.moveItem(at: temp, to: target)
            if existed { try? fileManager.removeItem(at: old) }
        } catch {
            if existed, fileManager.fileExists(atPath: old.path), !fileManager.fileExists(atPath: target.path) {
                try? fileManager.moveItem(at: old, to: target)
            }
            try? fileManager.removeItem(at: temp)
            throw error
        }
    }

    /// 将快照复制到目标同目录的唯一临时文件，再原子替换目标；绝不消耗快照本身（01）。
    private func atomicReplaceCopy(staged: URL, target: URL) throws {
        let parent = target.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let temp = parent.appendingPathComponent(".rollback-\(UUID().uuidString).tmp")
        try? fileManager.removeItem(at: temp)
        defer { try? fileManager.removeItem(at: temp) }
        try fileManager.copyItem(at: staged, to: temp)
        if fileManager.fileExists(atPath: target.path) {
            _ = try fileManager.replaceItemAt(target, withItemAt: temp, backupItemName: nil, options: [])
        } else {
            try fileManager.moveItem(at: temp, to: target)
        }
    }

    private func restoreSnapshot(
        appURL: URL,
        pluginsURL: URL?,
        record: UpdateRollbackRecord,
        snapshotURL: URL
    ) throws {
        try restoreAppBundle(from: appURL)
        try restorePlugins(from: pluginsURL ?? URL(fileURLWithPath: "/nonexistent"), record: record)
        try restoreMigrations(record, from: snapshotURL)
        if signApp { try signAndVerify() }
    }

    private func restoreAppBundle(from source: URL) throws {
        let parent = appBundle.deletingLastPathComponent()
        let temp = parent.appendingPathComponent(".toolbox-restore-\(UUID().uuidString).app", isDirectory: true)
        let old = parent.appendingPathComponent(".toolbox-old-\(UUID().uuidString).app", isDirectory: true)
        try? fileManager.removeItem(at: temp)
        try fileManager.copyItem(at: source, to: temp)
        let hadCurrent = fileManager.fileExists(atPath: appBundle.path)
        do {
            if hadCurrent { try fileManager.moveItem(at: appBundle, to: old) }
            try fileManager.moveItem(at: temp, to: appBundle)
            if hadCurrent { try? fileManager.removeItem(at: old) }
        } catch {
            if hadCurrent, fileManager.fileExists(atPath: old.path), !fileManager.fileExists(atPath: appBundle.path) {
                try? fileManager.moveItem(at: old, to: appBundle)
            }
            try? fileManager.removeItem(at: temp)
            throw error
        }
    }

    private func restorePlugins(from source: URL, record: UpdateRollbackRecord) throws {
        let parent = pluginsDirectory.deletingLastPathComponent()
        try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
        let temp = parent.appendingPathComponent(".plugins-restore-\(UUID().uuidString)", isDirectory: true)
        let old = parent.appendingPathComponent(".plugins-old-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.removeItem(at: temp)
        try? fileManager.removeItem(at: old)
        let sourceExists = fileManager.fileExists(atPath: source.path)
        if record.hadPluginsDirectory, !sourceExists {
            throw UpdateError.rollbackFailed("插件备份缺失")
        }
        if sourceExists {
            try fileManager.copyItem(at: source, to: temp)
        }
        let currentExists = fileManager.fileExists(atPath: pluginsDirectory.path)
        // 先改名保留现网目录，再移入恢复副本；任一步失败都原样改回（R3-02）。
        if currentExists {
            try fileManager.moveItem(at: pluginsDirectory, to: old)
        }
        do {
            if sourceExists {
                try fileManager.moveItem(at: temp, to: pluginsDirectory)
            } else if fileManager.fileExists(atPath: pluginsDirectory.path) {
                try fileManager.removeItem(at: pluginsDirectory)
            }
        } catch {
            // 恢复失败：清掉半成品目标并还原现网目录。
            if fileManager.fileExists(atPath: pluginsDirectory.path) {
                try? fileManager.removeItem(at: pluginsDirectory)
            }
            if currentExists, fileManager.fileExists(atPath: old.path) {
                try? fileManager.moveItem(at: old, to: pluginsDirectory)
            }
            try? fileManager.removeItem(at: temp)
            throw UpdateError.rollbackFailed(L10n.format("恢复插件目录失败：%@", error.localizedDescription))
        }
        try? fileManager.removeItem(at: temp)
        if fileManager.fileExists(atPath: old.path) {
            do { try fileManager.removeItem(at: old) }
            catch { NSLog("UpdateManager: 回滚插件目录成功但清理旧目录失败") }
        }
    }

    private func restoreMigrations(_ record: UpdateRollbackRecord, from snapshotRoot: URL) throws {
        if !record.defaultsKeys.isEmpty {
            let plistURL = snapshotRoot.appendingPathComponent("migrations/defaults.plist")
            guard let data = try? Data(contentsOf: plistURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                throw UpdateError.rollbackFailed(L10n.t("迁移的 defaults 快照缺失，已中止回滚并保留现网数据"))
            }
            let present = Set((plist["present"] as? [String]) ?? [])
            let values = (plist["values"] as? [String: Any]) ?? [:]
            for key in record.defaultsKeys {
                if present.contains(key), let value = values[key] {
                    defaults?.set(value, forKey: key)
                } else {
                    defaults?.removeObject(forKey: key)
                }
            }
        }
        for file in record.jsonFiles {
            let url = try migrationFileURL(file)
            let snapshot = snapshotRoot.appendingPathComponent("migrations/files").appendingPathComponent(file)
            if record.existedFiles.contains(file) {
                // 原本存在但快照缺失：绝不能落到 else 删除现网 JSON（R3-03）。
                guard fileManager.fileExists(atPath: snapshot.path) else {
                    throw UpdateError.rollbackFailed(L10n.format("迁移文件快照缺失：%@，已中止回滚并保留现网数据", file))
                }
                // 01：从快照复制到目标同目录临时文件再原子替换；快照本体必须保留到整次回滚提交成功。
                try atomicReplaceCopy(staged: snapshot, target: url)
            } else if fileManager.fileExists(atPath: url.path) {
                try fileManager.removeItem(at: url)
            }
        }
    }

    // MARK: - Signing

    /// 03：codesign 不接受的元数据才移除（FinderInfo / ResourceFork），保留 quarantine 等无关属性。
    /// 注意 `FileManager.enumerator(at:)` 不包含目录本身，外层 bundle 与 helper 的根目录必须单独处理。
    static func stripSignatureBlockingMetadata(in bundle: URL, fileManager: FileManager = .default) throws {
        let keys = ["com.apple.FinderInfo", "com.apple.ResourceFork"]
        guard fileManager.fileExists(atPath: bundle.path) else { return }
        var failures: [String] = []
        func strip(_ url: URL) {
            for key in keys {
                let result = removexattr(url.path, key, 0)
                if result != 0 {
                    let code = errno
                    // 93 = ENOATTR (macOS)；ENOENT/ENOTSUP 同样视为无需清理。
                    if code == 93 || code == ENOENT || code == ENOTSUP { continue }
                    failures.append("\(url.path) [\(key)]: \(String(cString: strerror(code)))")
                }
            }
        }
        strip(bundle)
        if let enumerator = fileManager.enumerator(
            at: bundle,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) {
            for case let url as URL in enumerator {
                // 不跟随符号链接；对链接本身也不做写入。
                if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { continue }
                strip(url)
            }
        }
        if let first = failures.first {
            throw UpdateError.applyFailed(L10n.format("清理签名元数据失败（%@ 处）：%@", String(failures.count), first))
        }
    }

    /// 更新器与插件 `resignHost` 共用的唯一签名实现：先 helper 固定 requirement、再外层、最后 verify。
    static func signAppBundle(_ bundle: URL, fileManager: FileManager = .default) throws {
        let helper = bundle.appendingPathComponent("Contents/Library/Helper/ToolboxAgent.app")
        if fileManager.fileExists(atPath: helper.path) {
            try stripSignatureBlockingMetadata(in: helper, fileManager: fileManager)
            try runCodesign([
                "--force", "--sign", "-", "--timestamp=none",
                "--requirements", "=designated => identifier \"local.toolbox.agent\"",
                helper.path,
            ])
        }
        try stripSignatureBlockingMetadata(in: bundle, fileManager: fileManager)
        try runCodesign([
            "--force", "--sign", "-", "--timestamp=none",
            "--requirements", "=designated => identifier \"local.toolbox.main\"",
            bundle.path,
        ])
        try runCodesign(["--verify", "--deep", "--strict", bundle.path])
    }

    private func signAndVerify() throws {
        try Self.signAppBundle(appBundle, fileManager: fileManager)
    }

    private static func runCodesign(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let target = arguments.last ?? ""
            let detail = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw UpdateError.applyFailed(L10n.format("codesign 失败（%@）：%@", target, detail))
        }
    }
}
