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
        defaults?.object(forKey: enabledKey(id)) as? Bool ?? true
    }

    func setEnabled(_ id: String, _ enabled: Bool) {
        defaults?.set(enabled, forKey: enabledKey(id))
        postChange()
    }

    var enabledPlugins: [InstalledPlugin] {
        plugins.filter { isEnabled($0.id) }
    }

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
            let manifestURL = url.appendingPathComponent("plugin.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
                  (try? manifest.validate()) != nil
            else {
                failures.append(url.lastPathComponent)
                NSLog("PluginStore: 插件加载失败 \(url.lastPathComponent)")
                continue
            }
            loaded.append(InstalledPlugin(manifest: manifest, directory: url))
        }
        plugins = loaded
        loadFailures = failures
    }

    // MARK: 安装 / 删除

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
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = target.appendingPathComponent("plugin.json.bak-\(stamp)")
            try? FileManager.default.copyItem(at: manifestURL, to: backup)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(manifest).write(to: manifestURL, options: .atomic)

        // 新安装默认停用，由用户手动开启；覆盖安装保留用户原有开关。
        if defaults?.object(forKey: enabledKey(manifest.id)) == nil {
            defaults?.set(false, forKey: enabledKey(manifest.id))
        }
        pruneBackups(in: target)
        load()
        postChange()
        return manifest
    }

    func uninstall(id: String) throws {
        guard let installed = plugin(id: id) else { return }
        try FileManager.default.removeItem(at: installed.directory)
        defaults?.removeObject(forKey: enabledKey(id))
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
