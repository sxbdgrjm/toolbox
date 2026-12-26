import Combine
import Foundation

/// 安装失败且恢复旧插件也失败时抛出：保留 `.old-*` 与 `.failed-*` 路径供人工恢复。
struct PluginInstallRecoveryError: LocalizedError {
    let original: String
    let recovery: String
    let oldBackup: URL?
    let failedDirectory: URL?

    var errorDescription: String? {
        var message = "插件安装失败：\(original)。恢复旧插件也未完成：\(recovery)。"
        if let oldBackup {
            message += "旧插件备份保留在：\(oldBackup.path)"
        }
        if let failedDirectory {
            message += "；半安装目录保留在：\(failedDirectory.path)"
        }
        message += "。请勿删除上述目录，可在处理完成后重启工具箱。"
        return message
    }
}

/// 已安装插件的读取、导入、删除与启用状态。放在 Shared，主 App 与 Agent 共用同一目录。
final class PluginStore: ObservableObject {
    static let shared = PluginStore()

    struct InstalledPlugin: Identifiable, Hashable {
        let manifest: PluginManifest
        let directory: URL
        var id: String { manifest.id }
    }

    @Published private(set) var plugins: [InstalledPlugin] = []
    @Published private(set) var loadFailures: [String] = []
    @Published private(set) var enabledIDs: Set<String> = []
    @Published private(set) var pinnedIDs: Set<String> = []
    @Published private(set) var trustedIDs: Set<String> = []
    @Published private(set) var lastUsed: [String: Date] = [:]
    /// 原生插件文件发生变化，需要重启才能重新加载 dylib 时置 true。
    @Published private(set) var nativePluginChanged = false

    /// 同进程内插件被卸载/移除时回调（Agent 的 NativePluginHost 用来清理已加载 dylib）。
    static var onPluginRemoved: ((String) -> Void)?

    /// secret 存在标记使用的 defaults；自检可替换为独立 suite。
    static var secretDefaults: UserDefaults? = UserDefaults(suiteName: SharedKeys.suiteName)

    /// C27-06：卸载过程中若在删目录后崩溃，靠这份清单在下次 load 时补清 Keychain 与 defaults 残留。
    /// C28-04：记录 pluginID 以便补清前确认插件目录确实已不存在（卸载失败/重装后不能误删现网 secret）。
    private struct PendingUninstall: Codable {
        let pluginID: String?
        let accounts: [String]
        let presenceKeys: [String]
        let defaultsKeys: [String]
    }

    private let defaults: UserDefaults?
    private let directory: URL
    private var observers: [NSObjectProtocol] = []
    private var lastNativeSignature: String?

    /// 批量更新期间的广播抑制计数：期间只本地 load()，结束后统一广播一次。
    private var batchDepth = 0
    private var pendingBroadcast = false

    /// 每次安装 / 移除 / 卸载都会递增，供 postInstall 完成后确认仍是同一代安装。
    private var installGenerations: [String: Int] = [:]
    private var nextGeneration = 0

    init(
        directory: URL? = nil,
        observesChanges: Bool = true,
        defaults: UserDefaults? = UserDefaults(suiteName: SharedKeys.suiteName)
    ) {
        self.directory = directory ?? Self.defaultDirectory
        self.defaults = defaults
        load()
        if observesChanges {
            observers.append(
                DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(SharedKeys.pluginsChangedNotification),
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    self?.load()
                }
            )
        }
    }

    deinit {
        for observer in observers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }

    static var defaultDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/plugins", isDirectory: true)
    }

    // MARK: 查询

    func plugin(id: String) -> InstalledPlugin? {
        plugins.first { $0.id == id }
    }

    func isEnabled(_ id: String) -> Bool {
        enabledIDs.contains(id)
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        if enabled {
            enabledIDs.insert(id)
        } else {
            enabledIDs.remove(id)
        }
        defaults?.set(enabled, forKey: enabledKey(id))
        postChange()
    }

    var enabledPlugins: [InstalledPlugin] {
        plugins.filter { isEnabled($0.id) }
    }

    func isPinned(_ id: String) -> Bool {
        pinnedIDs.contains(id)
    }

    /// 完全信任：放开文件路径、本机网络、Shell 确认等限制。默认关闭，导入时由用户显式开启。
    func isTrusted(_ id: String) -> Bool {
        trustedIDs.contains(id)
    }

    func setTrusted(_ id: String, _ trusted: Bool) {
        if trusted {
            trustedIDs.insert(id)
        } else {
            trustedIDs.remove(id)
        }
        defaults?.set(trusted, forKey: trustedKey(id))
        postChange()
    }

    func togglePinned(_ id: String) {
        if pinnedIDs.contains(id) {
            pinnedIDs.remove(id)
            defaults?.removeObject(forKey: pinnedKey(id))
        } else {
            pinnedIDs.insert(id)
            defaults?.set(true, forKey: pinnedKey(id))
        }
        // 置顶影响另一进程的排序，必须广播（接收端 load 元数据）。
        postChange()
    }

    func markUsed(_ id: String) {
        let now = Date()
        lastUsed[id] = now
        defaults?.set(now.timeIntervalSince1970, forKey: usedKey(id))
        // 最近使用影响另一进程的排序，必须广播（接收端 load 元数据）。
        postChange()
    }

    /// 置顶优先 → 最近使用 → 名称；管理模式下仍按这个顺序展示。
    func sortedPlugins(_ list: [InstalledPlugin]) -> [InstalledPlugin] {
        list.sorted { lhs, rhs in
            let lhsPinned = pinnedIDs.contains(lhs.id)
            let rhsPinned = pinnedIDs.contains(rhs.id)
            if lhsPinned != rhsPinned { return lhsPinned }
            let lhsUsed = lastUsed[lhs.id] ?? .distantPast
            let rhsUsed = lastUsed[rhs.id] ?? .distantPast
            if lhsUsed != rhsUsed { return lhsUsed > rhsUsed }
            return lhs.manifest.name.localizedStandardCompare(rhs.manifest.name) == .orderedAscending
        }
    }

    private func pinnedKey(_ id: String) -> String { "plugin.\(id).pinned" }
    private func usedKey(_ id: String) -> String { "plugin.\(id).lastUsedAt" }
    private func trustedKey(_ id: String) -> String { "plugin.\(id).trusted" }

    // MARK: 批量更新 / 代次

    /// 批量更新期间挂起跨进程 `pluginsChanged` 广播；install/remove 仍会本地 load()。
    /// 可重入；与 `endBatchUpdate()` 成对调用（建议 defer）。
    func beginBatchUpdate() {
        batchDepth += 1
    }

    func endBatchUpdate() {
        guard batchDepth > 0 else { return }
        batchDepth -= 1
        guard batchDepth == 0 else { return }
        if pendingBroadcast {
            pendingBroadcast = false
            DistributedNotificationCenter.default().post(
                name: Notification.Name(SharedKeys.pluginsChangedNotification),
                object: nil
            )
        }
    }

    /// 每次安装尝试、移除或卸载都会递增的进程内代次。
    func installationGeneration(for id: String) -> Int {
        installGenerations[id] ?? 0
    }

    private func bumpInstallationGeneration(_ id: String) {
        nextGeneration += 1
        installGenerations[id] = nextGeneration
    }

    /// 按当前规则预测导入/升级该 manifest 后插件是否仍处于启用状态（用于导入确认文案）。
    /// 规则：新装停用；覆盖已有仅当原本启用、旧 manifest 存在且本次没有任何新增权限才保持启用。
    func predictedEnabledAfterInstall(_ manifest: PluginManifest) -> Bool {
        guard (defaults?.object(forKey: enabledKey(manifest.id)) as? Bool) == true else { return false }
        guard let previous = plugin(id: manifest.id)?.manifest else { return false }
        let added = Set(manifest.permissions).subtracting(Set(previous.permissions))
        return added.isEmpty
    }

    // MARK: 加载

    private static let pendingUninstallsKey = "plugin.pendingUninstalls"

    private func pendingUninstalls() -> [PendingUninstall] {
        guard let data = defaults?.data(forKey: Self.pendingUninstallsKey),
              let list = try? JSONDecoder().decode([PendingUninstall].self, from: data)
        else { return [] }
        return list
    }

    private func savePendingUninstalls(_ list: [PendingUninstall]) {
        guard let defaults else { return }
        if list.isEmpty {
            defaults.removeObject(forKey: Self.pendingUninstallsKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Self.pendingUninstallsKey)
        }
    }

    private func pendingPluginID(for entry: PendingUninstall) -> String? {
        if let id = entry.pluginID { return id }
        // 兼容 4.0.13 旧清单（未存 pluginID）：从 plugin.<id>.enabled 键反推插件 id。
        for key in entry.defaultsKeys where key.hasPrefix("plugin.") && key.hasSuffix(".enabled") {
            let id = String(key.dropFirst("plugin.".count).dropLast(".enabled".count))
            if !id.isEmpty { return id }
        }
        return nil
    }

    private func cleanupPendingUninstalls() {
        let list = pendingUninstalls()
        guard !list.isEmpty else { return }
        let fm = FileManager.default
        var remaining: [PendingUninstall] = []
        for entry in list {
            // C28-04：插件目录还在，说明上次卸载未完成目录删除或插件已重装；
            // 此时不能动它的 secret/defaults（否则会误删仍在用插件的密钥）。
            if let pluginID = pendingPluginID(for: entry) {
                let pluginDirectory = directory.appendingPathComponent(pluginID, isDirectory: true)
                if fm.fileExists(atPath: pluginDirectory.path) {
                    remaining.append(entry)
                    continue
                }
            }
            var allDeleted = true
            for account in entry.accounts {
                // C28-05：直接以 Keychain.delete 的返回值判断是否删干净，不再用 Keychain.get 读取密钥值
                //（读取可能触发钥匙串授权弹窗；用户拒绝时返回 nil 还会误清 pending 清单）。
                if !Keychain.delete(account: account) {
                    allDeleted = false
                    NSLog("PluginStore: 补清卸载残留 secret 删除失败（将在下次重试）")
                }
            }
            for key in entry.presenceKeys { Self.secretDefaults?.removeObject(forKey: key) }
            for key in entry.defaultsKeys { defaults?.removeObject(forKey: key) }
            if !allDeleted {
                remaining.append(entry)
            }
        }
        savePendingUninstalls(remaining)
    }

    func load() {
        ensureDirectory()
        cleanupPendingMaintenance()
        cleanupPendingUninstalls()
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        var loaded: [InstalledPlugin] = []
        var failures: [String] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDirectory = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDirectory else { continue }
            let manifestURL = url.appendingPathComponent("plugin.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
                  (try? manifest.validate()) != nil
            else {
                failures.append(url.lastPathComponent)
                NSLog("PluginStore: 插件加载失败 \(url.lastPathComponent)")
                continue
            }
            guard manifest.id == url.lastPathComponent else {
                failures.append(url.lastPathComponent)
                NSLog("PluginStore: 目录名与插件 id 不一致 \(url.lastPathComponent) != \(manifest.id)")
                continue
            }
            loaded.append(InstalledPlugin(manifest: manifest, directory: url))
        }
        plugins = loaded
        loadFailures = failures
        enabledIDs = Set(loaded.filter { defaults?.object(forKey: enabledKey($0.id)) as? Bool ?? true }.map(\.id))
        pinnedIDs = Set(loaded.filter { defaults?.bool(forKey: pinnedKey($0.id)) == true }.map(\.id))
        trustedIDs = Set(loaded.filter { defaults?.bool(forKey: trustedKey($0.id)) == true }.map(\.id))
        var used: [String: Date] = [:]
        for plugin in loaded {
            let stamp = defaults?.double(forKey: usedKey(plugin.id)) ?? 0
            if stamp > 0 {
                used[plugin.id] = Date(timeIntervalSince1970: stamp)
            }
        }
        lastUsed = used

        let signature = Self.nativeSignature(for: loaded)
        if let lastNativeSignature, lastNativeSignature != signature {
            nativePluginChanged = true
        }
        lastNativeSignature = signature
    }

    private static func nativeSignature(for plugins: [InstalledPlugin]) -> String {
        plugins.compactMap { plugin -> String? in
            guard let native = plugin.manifest.native else { return nil }
            let dylib = plugin.directory.appendingPathComponent(native.dylib)
            let attrs = try? FileManager.default.attributesOfItem(atPath: dylib.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
            let inode = (attrs?[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
            return "\(plugin.id)|\(native.dylib)|\(native.entryClass)|\(size)|\(modified)|\(inode)"
        }
        .sorted()
        .joined(separator: "\n")
    }

    func clearNativePluginChange() {
        nativePluginChanged = false
    }

    // MARK: 安装 / 删除

    /// 删除加载失败的插件目录（不经过 plugin(id:) 查询）。
    func uninstallFailed(directoryName: String) throws {
        guard directoryName == (directoryName as NSString).lastPathComponent,
              !directoryName.isEmpty,
              !directoryName.hasPrefix("."),
              directoryName != ".",
              directoryName != ".." else { return }
        let target = directory.appendingPathComponent(directoryName, isDirectory: true)
        let root = directory.standardizedFileURL.path
        guard target.standardizedFileURL.path.hasPrefix(root + "/") else { return }
        try FileManager.default.removeItem(at: target)
        load()
        postChange()
    }

    // MARK: secret（按页面作用域隔离）

    /// 页面作用域纳入 secret account：主页面用 `main`，模块页面用 `module.<id>`。
    static func secretAccount(pluginID: String, fieldID: String, pageID: String? = nil) -> String {
        "plugin.\(pluginID).\(secretPageKey(pageID)).\(fieldID)"
    }

    /// 旧版不区分页面的 account（仅用于迁移/清理旧键）。
    static func legacySecretAccount(pluginID: String, fieldID: String) -> String {
        "plugin.\(pluginID).\(fieldID)"
    }

    private static func secretPageKey(_ pageID: String?) -> String {
        if let pageID, !pageID.isEmpty { return "module.\(pageID)" }
        return "main"
    }

    private static func secretPresenceKey(pluginID: String, fieldID: String, pageID: String?) -> String {
        secretAccount(pluginID: pluginID, fieldID: fieldID, pageID: pageID) + ".hasSecret"
    }

    private static func legacySecretPresenceKey(pluginID: String, fieldID: String) -> String {
        "plugin.\(pluginID).\(fieldID).hasSecret"
    }

    /// nil 表示尚未探测过；false 表示已确认没有 secret。
    static func storedSecretPresence(pluginID: String, fieldID: String, pageID: String? = nil) -> Bool? {
        let key = secretPresenceKey(pluginID: pluginID, fieldID: fieldID, pageID: pageID)
        guard secretDefaults?.object(forKey: key) != nil else { return nil }
        return secretDefaults?.bool(forKey: key)
    }

    static func setStoredSecretPresence(_ present: Bool, pluginID: String, fieldID: String, pageID: String? = nil) {
        let key = secretPresenceKey(pluginID: pluginID, fieldID: fieldID, pageID: pageID)
        secretDefaults?.set(present, forKey: key)
    }

    /// 旧版存在标记（仅迁移/清理用）。
    static func legacyStoredSecretPresence(pluginID: String, fieldID: String) -> Bool? {
        let key = legacySecretPresenceKey(pluginID: pluginID, fieldID: fieldID)
        guard secretDefaults?.object(forKey: key) != nil else { return nil }
        return secretDefaults?.bool(forKey: key)
    }

    /// 删除一把 Keychain secret。C29-01：直接以 `Keychain.delete` 的状态结果为准，
    /// 不再用 `Keychain.get` 回读密钥值（回读可能触发钥匙串授权弹窗，拒绝时返回 nil 会误判已删除）。
    @discardableResult
    static func deleteSecret(account: String) -> Bool {
        Keychain.delete(account: account)
    }

    /// 清理旧版全局 secret 与存在标记（迁移完成后或卸载/清空主页面时调用）。
    static func clearLegacySecret(pluginID: String, fieldID: String, removePresence: Bool = true) {
        Keychain.delete(account: legacySecretAccount(pluginID: pluginID, fieldID: fieldID))
        if removePresence {
            secretDefaults?.removeObject(forKey: legacySecretPresenceKey(pluginID: pluginID, fieldID: fieldID))
        }
    }

    /// 完全信任模式下解析文件路径：绝对路径/~ 原样展开，相对路径锚定插件 output/。
    static func resolveTrustedPath(
        _ rawPath: String,
        pluginID: String,
        pluginDirectory: URL?
    ) -> String {
        let expanded = (rawPath as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return expanded }
        let root: URL
        if let pluginDirectory {
            root = pluginDirectory.appendingPathComponent("output", isDirectory: true)
        } else {
            root = defaultDirectory
                .appendingPathComponent(pluginID, isDirectory: true)
                .appendingPathComponent("output", isDirectory: true)
        }
        return root.appendingPathComponent(expanded).path
    }

    // MARK: 安装

    /// 安装 zip 插件包：保留任意资源文件；保留旧主页面 / 模块页面 values 与 output/。
    /// - Parameter notify: 是否广播 `pluginsChanged`（批量更新期间可传 false 或配合 begin/endBatchUpdate）。
    @discardableResult
    func installPreparedPackage(
        _ prepared: PreparedPluginPackage,
        preserveTrust: Bool = false,
        notify: Bool = true
    ) throws -> PluginManifest {
        let manifest = prepared.manifest
        try manifest.validate()
        ensureDirectory()

        let previousManifest = plugin(id: manifest.id)?.manifest
        let wasTrusted = isTrusted(manifest.id)
        let target = directory.appendingPathComponent(manifest.id, isDirectory: true)
        let oldBackup = directory.appendingPathComponent(".old-\(UUID().uuidString)", isDirectory: true)
        let failedTarget = directory.appendingPathComponent(".failed-\(UUID().uuidString)", isDirectory: true)
        let retainedDirectory = retainedDataDirectory(for: manifest.id)
        var movedOld = false

        do {
            if FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.moveItem(at: target, to: oldBackup)
                movedOld = true
            }
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

            let children = (try? FileManager.default.contentsOfDirectory(
                at: prepared.contentRoot,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )) ?? []
            for child in children {
                try FileManager.default.copyItem(
                    at: child,
                    to: target.appendingPathComponent(child.lastPathComponent)
                )
            }

            // 旧用户数据优先：主页面 values.json、全部合法 values-<module>.json、output 都不随包覆盖。
            // 恢复失败不再 try? 忽略，而是让安装失败并回滚旧插件。
            if movedOld {
                try restoreUserData(from: oldBackup, to: target)
                let oldManifest = oldBackup.appendingPathComponent("plugin.json")
                if FileManager.default.fileExists(atPath: oldManifest.path) {
                    let stamp = Int(Date().timeIntervalSince1970 * 1000)
                    let suffix = UUID().uuidString.prefix(4)
                    try FileManager.default.copyItem(
                        at: oldManifest,
                        to: target.appendingPathComponent("plugin.json.bak-\(stamp)-\(suffix)")
                    )
                }
            }
            // 之前 removeForUpdate 保留的用户数据（重装 / 升级续用）。
            try restoreRetainedUserData(from: retainedDirectory, to: target)

            // 新目录可用后再清旧备份；删除失败只记录，下次启动 / 下次安装重试（C20-01）。
            if movedOld {
                do {
                    try FileManager.default.removeItem(at: oldBackup)
                } catch {
                    schedulePendingCleanup(oldBackup.lastPathComponent)
                }
            }
            if FileManager.default.fileExists(atPath: retainedDirectory.path) {
                do {
                    try FileManager.default.removeItem(at: retainedDirectory)
                } catch {
                    schedulePendingCleanup(relativeRetainedPath(for: manifest.id))
                }
            }

            let previousPermissions = Set(previousManifest?.permissions ?? [])
            let newPermissions = Set(manifest.permissions)
            // 任何权限扩张（不再只限四项）都要求重新确认：自动停用；没有旧 manifest 按新装处理。
            let expandedPermissions = previousManifest == nil
                || !newPermissions.subtracting(previousPermissions).isEmpty
            let keepEnabled = !expandedPermissions
                && (defaults?.object(forKey: enabledKey(manifest.id)) as? Bool) == true
            if !keepEnabled {
                defaults?.set(false, forKey: enabledKey(manifest.id))
            }
            defaults?.removeObject(forKey: trustedKey(manifest.id))
            // 升级包安装：仅当旧版本已信任且新版本没有增加权限时保留信任。
            if preserveTrust, wasTrusted, previousManifest != nil,
               newPermissions.isSubset(of: previousPermissions) {
                defaults?.set(true, forKey: trustedKey(manifest.id))
                trustedIDs.insert(manifest.id)
            }
            pruneBackups(in: target)
            load()
            bumpInstallationGeneration(manifest.id)
            if notify { postChange() }
            return manifest
        } catch {
            let originalError = error
            let recovery = recoverFailedInstall(
                target: target,
                oldBackup: oldBackup,
                failedTarget: failedTarget,
                movedOld: movedOld
            )
            bumpInstallationGeneration(manifest.id)
            if let recovery {
                throw PluginInstallRecoveryError(
                    original: originalError.localizedDescription,
                    recovery: recovery.message,
                    oldBackup: recovery.oldBackup,
                    failedDirectory: recovery.failedDirectory
                )
            }
            throw originalError
        }
    }

    /// 恢复半安装目录：先把半成品移成 `.failed-*`，再把 `.old-*` 移回；成功删除 `.failed-*`。
    /// 返回 nil 表示恢复成功；否则返回需保留的目录与原因。
    private func recoverFailedInstall(
        target: URL,
        oldBackup: URL,
        failedTarget: URL,
        movedOld: Bool
    ) -> (message: String, oldBackup: URL?, failedDirectory: URL?)? {
        let fm = FileManager.default
        var failedDirectory: URL?

        if fm.fileExists(atPath: target.path) {
            do {
                try fm.moveItem(at: target, to: failedTarget)
                failedDirectory = failedTarget
            } catch {
                // 改名失败时退回尝试直接删除半成品；仍失败则报告恢复失败。
                do {
                    try fm.removeItem(at: target)
                } catch {
                    return (
                        "无法移走半安装目录：\(error.localizedDescription)",
                        movedOld ? oldBackup : nil,
                        nil
                    )
                }
            }
        }

        if movedOld {
            do {
                try fm.moveItem(at: oldBackup, to: target)
            } catch {
                return (
                    "无法把旧插件目录移回：\(error.localizedDescription)",
                    oldBackup,
                    failedDirectory
                )
            }
        }

        if let failedDirectory {
            do {
                try fm.removeItem(at: failedDirectory)
            } catch {
                // 旧插件已恢复；半安装目录删不掉就记录，下次启动重试。
                schedulePendingCleanup(failedDirectory.lastPathComponent)
            }
        }
        return nil
    }

    // MARK: 升级移除 / 卸载

    /// 升级包移除插件：只移除程序文件与常规开关状态；用户数据搬到隐藏保留区（`.removed/<id>`）供回滚/重装恢复，Keychain 保留。
    func removeForUpdate(id: String, notify: Bool = true) throws {
        guard let installed = plugin(id: id) else { return }
        let fm = FileManager.default
        ensureDirectory()

        let dataItems = Self.userDataItems(in: installed.directory)
        let retainedDirectory = retainedDataDirectory(for: id)
        if !dataItems.isEmpty {
            if fm.fileExists(atPath: retainedDirectory.path) {
                try fm.removeItem(at: retainedDirectory)
            }
            try fm.createDirectory(at: retainedDirectory, withIntermediateDirectories: true)
            do {
                for item in dataItems {
                    try fm.moveItem(
                        at: item,
                        to: retainedDirectory.appendingPathComponent(item.lastPathComponent)
                    )
                }
            } catch {
                // 搬移数据失败：把所有已搬走的项放回原处，保持插件目录完整。
                for item in dataItems {
                    let moved = retainedDirectory.appendingPathComponent(item.lastPathComponent)
                    if fm.fileExists(atPath: moved.path) {
                        try? fm.moveItem(at: moved, to: installed.directory.appendingPathComponent(item.lastPathComponent))
                    }
                }
                try? fm.removeItem(at: retainedDirectory)
                throw error
            }
        }

        do {
            try fm.removeItem(at: installed.directory)
        } catch {
            // 程序目录删除失败：把用户数据搬回，尽量恢复原状。
            for item in dataItems {
                let moved = retainedDirectory.appendingPathComponent(item.lastPathComponent)
                if fm.fileExists(atPath: moved.path) {
                    try? fm.moveItem(at: moved, to: installed.directory.appendingPathComponent(item.lastPathComponent))
                }
            }
            if dataItems.isEmpty || !fm.fileExists(atPath: retainedDirectory.path) {
                try? fm.removeItem(at: retainedDirectory)
            }
            throw error
        }

        defaults?.removeObject(forKey: enabledKey(id))
        defaults?.removeObject(forKey: pinnedKey(id))
        defaults?.removeObject(forKey: usedKey(id))
        defaults?.removeObject(forKey: trustedKey(id))
        load()
        bumpInstallationGeneration(id)
        Self.onPluginRemoved?(id)
        if notify { postChange() }
    }

    func uninstall(id: String) throws {
        guard let installed = plugin(id: id) else { return }
        let fm = FileManager.default

        // C27-06：先收集待清理的 secret/defaults 清单并持久化，再删目录；中途崩溃下次 load 可补清。
        var pendingAccounts: [String] = []
        var pendingPresenceKeys: [String] = []
        var pendingDefaultsKeys: [String] = []
        for field in installed.manifest.fields where field.resolvedKind == .secret {
            pendingAccounts.append(Self.secretAccount(pluginID: id, fieldID: field.id, pageID: nil))
            pendingPresenceKeys.append(Self.secretPresenceKey(pluginID: id, fieldID: field.id, pageID: nil))
            pendingAccounts.append(Self.legacySecretAccount(pluginID: id, fieldID: field.id))
            pendingPresenceKeys.append(Self.legacySecretPresenceKey(pluginID: id, fieldID: field.id))
        }
        for module in installed.manifest.modules ?? [] {
            for field in module.fields where field.resolvedKind == .secret {
                pendingAccounts.append(Self.secretAccount(pluginID: id, fieldID: field.id, pageID: module.id))
                pendingPresenceKeys.append(Self.secretPresenceKey(pluginID: id, fieldID: field.id, pageID: module.id))
            }
        }
        pendingDefaultsKeys = [enabledKey(id), pinnedKey(id), usedKey(id), trustedKey(id)]
        var pendingList = pendingUninstalls()
        let previousPendingList = pendingList
        pendingList.append(PendingUninstall(
            pluginID: id,
            accounts: Array(Set(pendingAccounts)),
            presenceKeys: Array(Set(pendingPresenceKeys)),
            defaultsKeys: pendingDefaultsKeys
        ))
        savePendingUninstalls(pendingList)

        // C26-04：先移除插件目录；目录删不掉时直接抛错，secret 与 presence 原样保留。
        // C28-04：删目录失败要撤回刚写入的 pending 条目，避免下次 load 误清仍在用插件的 secret。
        do {
            try fm.removeItem(at: installed.directory)
        } catch {
            savePendingUninstalls(previousPendingList)
            throw error
        }

        // 目录已成功移除后再清理主页面 + 全部模块页面的 secret 以及旧版全局键。
        var secretFieldIDs = Set<String>()
        for field in installed.manifest.fields where field.resolvedKind == .secret {
            let account = Self.secretAccount(pluginID: id, fieldID: field.id, pageID: nil)
            let deleted = Self.deleteSecret(account: account)
            Self.setStoredSecretPresence(false, pluginID: id, fieldID: field.id, pageID: nil)
            if !deleted { NSLog("PluginStore: 卸载时 Keychain 删除未确认 id=\(id) field=\(field.id)") }
            secretFieldIDs.insert(field.id)
        }
        for module in installed.manifest.modules ?? [] {
            for field in module.fields where field.resolvedKind == .secret {
                let account = Self.secretAccount(pluginID: id, fieldID: field.id, pageID: module.id)
                let deleted = Self.deleteSecret(account: account)
                Self.setStoredSecretPresence(false, pluginID: id, fieldID: field.id, pageID: module.id)
                if !deleted { NSLog("PluginStore: 卸载时 Keychain 删除未确认 id=\(id) module=\(module.id) field=\(field.id)") }
                secretFieldIDs.insert(field.id)
            }
        }
        for fieldID in secretFieldIDs {
            Self.clearLegacySecret(pluginID: id, fieldID: fieldID)
        }

        // 用户显式卸载：保留区里的历史数据也一并删除；删除失败记录路径，便于人工清理。
        let retained = retainedDataDirectory(for: id)
        if fm.fileExists(atPath: retained.path) {
            do { try fm.removeItem(at: retained) }
            catch { NSLog("PluginStore: 卸载后清理保留数据失败，路径保留供人工清理：%@", retained.path) }
        }
        defaults?.removeObject(forKey: enabledKey(id))
        defaults?.removeObject(forKey: pinnedKey(id))
        defaults?.removeObject(forKey: usedKey(id))
        defaults?.removeObject(forKey: trustedKey(id))
        enabledIDs.remove(id)
        pinnedIDs.remove(id)
        trustedIDs.remove(id)
        lastUsed.removeValue(forKey: id)
        cleanupPendingUninstalls()
        load()
        bumpInstallationGeneration(id)
        Self.onPluginRemoved?(id)
        postChange()
    }

    func exportPackageData(for id: String, includeUserData: Bool = false) throws -> Data {
        guard let installed = plugin(id: id) else {
            throw PluginValidationError.unreadable
        }
        return try PluginPackage.exportArchive(
            from: installed.directory,
            manifest: installed.manifest,
            includeUserData: includeUserData
        )
    }

    // MARK: 私有

    private func retainedDataDirectory(for id: String) -> URL {
        directory.appendingPathComponent(".removed", isDirectory: true)
            .appendingPathComponent(id, isDirectory: true)
    }

    private func relativeRetainedPath(for id: String) -> String {
        ".removed/\(id)"
    }

    /// 插件目录里的用户数据项：values.json、合法 values-<module>.json 与 output 目录（均排除符号链接）。
    private static func userDataItems(in pluginDirectory: URL) -> [URL] {
        let fm = FileManager.default
        var items: [URL] = []
        let children = (try? fm.contentsOfDirectory(
            at: pluginDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in children {
            let name = child.lastPathComponent
            let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            if values?.isSymbolicLink == true { continue }
            if name == "values.json" {
                if values?.isRegularFile == true { items.append(child) }
                continue
            }
            if PluginPackage.isModuleValuesFileName(name) {
                if values?.isRegularFile == true { items.append(child) }
                continue
            }
            if name == "output", values?.isDirectory == true {
                items.append(child)
            }
        }
        return items.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func isRegularNonSymlinkFile(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }
        return values.isSymbolicLink != true && values.isRegularFile == true
    }

    /// 把旧插件目录的用户数据复制回新目录（覆盖新包内同名文件），任一步失败都抛错。
    private func restoreUserData(from oldDirectory: URL, to target: URL) throws {
        let fm = FileManager.default
        let oldValues = oldDirectory.appendingPathComponent("values.json", isDirectory: false)
        if fm.fileExists(atPath: oldValues.path), isRegularNonSymlinkFile(oldValues) {
            try replaceItem(at: target.appendingPathComponent("values.json"), with: oldValues)
        }
        let oldChildren = (try? fm.contentsOfDirectory(
            at: oldDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in oldChildren {
            let name = child.lastPathComponent
            guard PluginPackage.isModuleValuesFileName(name), isRegularNonSymlinkFile(child) else { continue }
            try replaceItem(at: target.appendingPathComponent(name), with: child)
        }
        let oldOutput = oldDirectory.appendingPathComponent("output", isDirectory: true)
        if let values = try? oldOutput.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
           values.isDirectory == true, values.isSymbolicLink != true {
            try replaceItem(at: target.appendingPathComponent("output", isDirectory: true), with: oldOutput)
        }
    }

    /// 恢复 removeForUpdate 保留的数据：只在目标缺少对应项时复制（不覆盖旧备份已恢复的数据）。
    private func restoreRetainedUserData(from retainedDirectory: URL, to target: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: retainedDirectory.path) else { return }
        let children = (try? fm.contentsOfDirectory(
            at: retainedDirectory,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in children {
            let name = child.lastPathComponent
            let destination = target.appendingPathComponent(name)
            if fm.fileExists(atPath: destination.path) { continue }
            let values = try? child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey])
            if values?.isSymbolicLink == true { continue }
            if name == "values.json" || PluginPackage.isModuleValuesFileName(name) {
                guard values?.isRegularFile == true else { continue }
                try fm.copyItem(at: child, to: destination)
            } else if name == "output", values?.isDirectory == true {
                try fm.copyItem(at: child, to: destination)
            }
        }
    }

    private func replaceItem(at destination: URL, with source: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            try fm.removeItem(at: destination)
        }
        try fm.copyItem(at: source, to: destination)
    }

    // MARK: 维护清理（.old-* / .failed-* / .removed/<id>）

    private static let pendingCleanupKey = "plugin.maintenance.pendingCleanup"

    private func pendingCleanupEntries() -> [String] {
        defaults?.stringArray(forKey: Self.pendingCleanupKey) ?? []
    }

    private func schedulePendingCleanup(_ relativeName: String) {
        var entries = pendingCleanupEntries()
        guard !entries.contains(relativeName) else { return }
        entries.append(relativeName)
        defaults?.set(entries, forKey: Self.pendingCleanupKey)
    }

    /// 重试上次失败的清理；只处理 plugins 根目录下的 `.old-*` / `.failed-*` 与 `.removed/<id>`。
    private func cleanupPendingMaintenance() {
        let entries = pendingCleanupEntries()
        guard !entries.isEmpty else { return }
        let fm = FileManager.default
        let root = directory.standardizedFileURL.path
        var remaining: [String] = []
        for entry in entries {
            let allowed: Bool
            if entry.hasPrefix(".old-") || entry.hasPrefix(".failed-") {
                allowed = entry == (entry as NSString).lastPathComponent && !entry.contains("/")
            } else if entry.hasPrefix(".removed/") {
                let rest = String(entry.dropFirst(".removed/".count))
                allowed = !rest.isEmpty && rest == (rest as NSString).lastPathComponent
            } else {
                allowed = false
            }
            guard allowed else { continue }
            let url = directory.appendingPathComponent(entry, isDirectory: true).standardizedFileURL
            guard url.path.hasPrefix(root + "/") else { continue }
            if fm.fileExists(atPath: url.path) {
                do {
                    try fm.removeItem(at: url)
                } catch {
                    remaining.append(entry)
                    continue
                }
            }
        }
        if remaining != entries {
            defaults?.set(remaining, forKey: Self.pendingCleanupKey)
        }
    }

    private func pruneBackups(in directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        let backups = files
            .filter { $0.lastPathComponent.hasPrefix("plugin.json.bak-") }
            .sorted { lhs, rhs in
                let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return left > right
            }
        for backup in backups.dropFirst(3) {
            try? FileManager.default.removeItem(at: backup)
        }
        // 顺带重试清理遗留的 .old-* / .failed-* / .removed/<id>。
        cleanupPendingMaintenance()
    }

    private func enabledKey(_ id: String) -> String {
        "plugin.\(id).enabled"
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func postChange() {
        if batchDepth > 0 {
            pendingBroadcast = true
            return
        }
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.pluginsChangedNotification),
            object: nil
        )
    }
}
