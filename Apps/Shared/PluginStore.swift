import Combine
import Foundation

/// 已安装插件的读取、导入、删除与启用状态。放在 Shared，主 App 与 Agent 共用同一目录。
final class PluginStore: ObservableObject {
    static let shared = PluginStore()
    static let pluginFileExtension = "toolboxplugin"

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

    private let defaults = UserDefaults(suiteName: SharedKeys.suiteName)
    private let directory: URL
    private var observers: [NSObjectProtocol] = []

    init(directory: URL? = nil, observesChanges: Bool = true) {
        self.directory = directory ?? Self.defaultDirectory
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
    }

    func markUsed(_ id: String) {
        let now = Date()
        lastUsed[id] = now
        defaults?.set(now.timeIntervalSince1970, forKey: usedKey(id))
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

    // MARK: 加载

    func load() {
        ensureDirectory()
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
                  (try? manifest.validate(mode: .load)) != nil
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
    }

    // MARK: 安装 / 删除

    /// 删除加载失败的插件目录（不经过 plugin(id:) 查询）。
    func uninstallFailed(directoryName: String) throws {
        guard directoryName == (directoryName as NSString).lastPathComponent,
              !directoryName.isEmpty,
              directoryName != ".",
              directoryName != ".." else { return }
        let target = directory.appendingPathComponent(directoryName, isDirectory: true)
        let root = directory.standardizedFileURL.path
        guard target.standardizedFileURL.path.hasPrefix(root + "/") else { return }
        try FileManager.default.removeItem(at: target)
        load()
        postChange()
    }

    static func secretAccount(pluginID: String, fieldID: String) -> String {
        "plugin.\(pluginID).\(fieldID)"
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

    private static let sharedDefaults = UserDefaults(suiteName: SharedKeys.suiteName)

    private static func secretPresenceKey(pluginID: String, fieldID: String) -> String {
        "plugin.\(pluginID).\(fieldID).hasSecret"
    }

    /// nil 表示尚未探测过；false 表示已确认没有 secret。
    static func storedSecretPresence(pluginID: String, fieldID: String) -> Bool? {
        let key = secretPresenceKey(pluginID: pluginID, fieldID: fieldID)
        guard sharedDefaults?.object(forKey: key) != nil else { return nil }
        return sharedDefaults?.bool(forKey: key)
    }

    static func setStoredSecretPresence(_ present: Bool, pluginID: String, fieldID: String) {
        sharedDefaults?.set(present, forKey: secretPresenceKey(pluginID: pluginID, fieldID: fieldID))
    }

    @discardableResult
    func install(from url: URL) throws -> PluginManifest {
        guard let data = try? Data(contentsOf: url) else {
            throw PluginValidationError.unreadable
        }
        guard data.count <= 2 * 1024 * 1024 else {
            throw PluginValidationError.unreadable
        }
        return try install(data: data)
    }

    @discardableResult
    func install(data: Data) throws -> PluginManifest {
        guard data.count <= 2 * 1024 * 1024 else {
            throw PluginValidationError.unreadable
        }
        let manifest: PluginManifest
        do {
            manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
        } catch {
            throw PluginValidationError.unreadable
        }
        try manifest.validate()

        ensureDirectory()
        let target = directory.appendingPathComponent(manifest.id, isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)

        // 覆盖安装：保留旧版备份，便于回滚
        let manifestURL = target.appendingPathComponent("plugin.json")
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            let stamp = Int(Date().timeIntervalSince1970 * 1000)
            let suffix = UUID().uuidString.prefix(4)
            let backup = target.appendingPathComponent("plugin.json.bak-\(stamp)-\(suffix)")
            try? FileManager.default.copyItem(at: manifestURL, to: backup)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)

        // 新安装默认停用；覆盖安装时若新增了高危权限，也强制停用要求重新确认。
        let previousPermissions = Set(plugin(id: manifest.id)?.manifest.permissions ?? [])
        let newPermissions = Set(manifest.permissions)
        let highRisk: Set<PluginPermission> = [.shell, .files, .network, .shortcuts]
        let expandedHighRisk = !newPermissions.subtracting(previousPermissions).intersection(highRisk).isEmpty
        if defaults?.object(forKey: enabledKey(manifest.id)) == nil || expandedHighRisk {
            defaults?.set(false, forKey: enabledKey(manifest.id))
        }
        // 任何重新导入都要求重新授权完全信任，避免新版本静默继承旧信任
        defaults?.removeObject(forKey: trustedKey(manifest.id))
        pruneBackups(in: target)
        load()
        postChange()
        return manifest
    }

    /// 安装 zip 插件包：保留任意资源文件，优先保留旧的 values.json 与 output/。
    @discardableResult
    func installPreparedPackage(_ prepared: PreparedPluginPackage) throws -> PluginManifest {
        let manifest = prepared.manifest
        try manifest.validate()
        ensureDirectory()

        let previousManifest = plugin(id: manifest.id)?.manifest
        let target = directory.appendingPathComponent(manifest.id, isDirectory: true)
        let oldBackup = directory.appendingPathComponent(".old-\(UUID().uuidString)", isDirectory: true)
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

            // 旧用户数据优先：values.json / output 不随包覆盖
            let newValues = target.appendingPathComponent("values.json")
            let newOutput = target.appendingPathComponent("output", isDirectory: true)
            if movedOld {
                let oldValues = oldBackup.appendingPathComponent("values.json")
                let oldOutput = oldBackup.appendingPathComponent("output", isDirectory: true)
                if FileManager.default.fileExists(atPath: oldValues.path) {
                    try? FileManager.default.removeItem(at: newValues)
                    try? FileManager.default.copyItem(at: oldValues, to: newValues)
                }
                if FileManager.default.fileExists(atPath: oldOutput.path) {
                    try? FileManager.default.removeItem(at: newOutput)
                    try? FileManager.default.copyItem(at: oldOutput, to: newOutput)
                }
                let oldManifest = oldBackup.appendingPathComponent("plugin.json")
                if FileManager.default.fileExists(atPath: oldManifest.path) {
                    let stamp = Int(Date().timeIntervalSince1970 * 1000)
                    let suffix = UUID().uuidString.prefix(4)
                    try? FileManager.default.copyItem(
                        at: oldManifest,
                        to: target.appendingPathComponent("plugin.json.bak-\(stamp)-\(suffix)")
                    )
                }
            }

            if movedOld { try? FileManager.default.removeItem(at: oldBackup) }

            let previousPermissions = Set(previousManifest?.permissions ?? [])
            let newPermissions = Set(manifest.permissions)
            let highRisk: Set<PluginPermission> = [.shell, .files, .network, .shortcuts]
            let expandedHighRisk = !newPermissions.subtracting(previousPermissions).intersection(highRisk).isEmpty
            if defaults?.object(forKey: enabledKey(manifest.id)) == nil || expandedHighRisk {
                defaults?.set(false, forKey: enabledKey(manifest.id))
            }
            defaults?.removeObject(forKey: trustedKey(manifest.id))
            pruneBackups(in: target)
            load()
            postChange()
            return manifest
        } catch {
            // 恢复旧插件目录，避免失败后插件丢失
            try? FileManager.default.removeItem(at: target)
            if movedOld {
                try? FileManager.default.moveItem(at: oldBackup, to: target)
            }
            throw error
        }
    }

    func uninstall(id: String) throws {
        guard let installed = plugin(id: id) else { return }
        for field in installed.manifest.fields where field.resolvedKind == .secret {
            Keychain.delete(account: Self.secretAccount(pluginID: id, fieldID: field.id))
            Self.setStoredSecretPresence(false, pluginID: id, fieldID: field.id)
        }
        try FileManager.default.removeItem(at: installed.directory)
        defaults?.removeObject(forKey: enabledKey(id))
        defaults?.removeObject(forKey: pinnedKey(id))
        defaults?.removeObject(forKey: usedKey(id))
        defaults?.removeObject(forKey: trustedKey(id))
        enabledIDs.remove(id)
        pinnedIDs.remove(id)
        trustedIDs.remove(id)
        lastUsed.removeValue(forKey: id)
        load()
        postChange()
    }

    func exportData(for id: String) throws -> Data {
        guard let installed = plugin(id: id) else {
            throw PluginValidationError.unreadable
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(installed.manifest)
    }

    /// 插件目录是否带资源文件（脚本/图片等）；有则导出 zip 包。
    func hasPackageResources(id: String) -> Bool {
        guard let installed = plugin(id: id) else { return false }
        let children = (try? FileManager.default.contentsOfDirectory(
            at: installed.directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return children.contains { child in
            let name = child.lastPathComponent
            return name != "plugin.json" && name != "values.json"
                && name != "output" && !name.hasPrefix("plugin.json.bak-")
        }
    }

    func exportPackageData(for id: String) throws -> Data {
        guard let installed = plugin(id: id) else {
            throw PluginValidationError.unreadable
        }
        return try PluginPackage.exportArchive(
            from: installed.directory,
            manifest: installed.manifest
        )
    }

    // MARK: 私有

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
    }

    private func enabledKey(_ id: String) -> String {
        "plugin.\(id).enabled"
    }

    private func ensureDirectory() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    private func postChange() {
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.pluginsChangedNotification),
            object: nil
        )
    }
}
