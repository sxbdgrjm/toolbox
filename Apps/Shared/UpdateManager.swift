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

    func loadState() -> UpdateState {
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
        if changed { saveState(state) }
        return state
    }

    private func saveState(_ state: UpdateState) {
        do {
            try fileManager.createDirectory(at: updatesDirectory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(state).write(to: stateURL, options: .atomic)
        } catch {
            NSLog("UpdateManager: 保存状态失败 %@", error.localizedDescription)
        }
    }

    func plan(for manifest: UpdateManifest) throws -> UpdatePlan {
        guard let newSemver = manifest.semver else {
            throw UpdateError.invalidManifest("version 必须是 x.y.z")
        }
        guard let currentSemver = SemVer(currentVersion) else {
            throw UpdateError.incompatible("当前版本无法识别：\(currentVersion)")
        }
        guard newSemver > currentSemver else {
            if newSemver == currentSemver {
                throw UpdateError.incompatible("已安装 v\(currentSemver)，无需重复更新")
            }
            throw UpdateError.incompatible("不能降级：当前 v\(currentSemver)，升级包 v\(newSemver)")
        }
        if let min = manifest.minVersion, let minSemver = SemVer(min), currentSemver < minSemver {
            throw UpdateError.incompatible("升级包需要 v\(minSemver) 或更高版本，当前 v\(currentSemver)")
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
        refreshPlugins: () -> Void = {}
    ) throws -> UpdateState {
        let manifest = prepared.manifest
        let plan = try plan(for: manifest)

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
            throw UpdateError.applyFailed("插件包准备失败：\(error.localizedDescription)")
        }
        defer { for package in pluginPackages { PluginPackage.cleanup(package) } }

        let snapshot = updatesDirectory.appendingPathComponent(".snapshot-\(UUID().uuidString)", isDirectory: true)
        try? fileManager.createDirectory(at: updatesDirectory, withIntermediateDirectories: true)
        do {
            try fileManager.createDirectory(at: snapshot, withIntermediateDirectories: true)
            try fileManager.copyItem(at: appBundle, to: snapshot.appendingPathComponent("app", isDirectory: true))
            let hadPlugins = fileManager.fileExists(atPath: pluginsDirectory.path)
            if hadPlugins {
                try fileManager.copyItem(at: pluginsDirectory, to: snapshot.appendingPathComponent("plugins", isDirectory: true))
            }
            let migrationSnapshot = try snapshotMigrations(
                manifest,
                updatedPluginIDs: pluginPackages.map(\.manifest.id),
                into: snapshot
            )
            let record = UpdateRollbackRecord(
                previousVersion: plan.currentVersion,
                appliedVersion: plan.newVersion,
                appliedAt: Date().timeIntervalSince1970,
                defaultsKeys: migrationSnapshot.defaultsKeys,
                jsonFiles: migrationSnapshot.jsonFiles,
                existedFiles: migrationSnapshot.existedFiles,
                hadPluginsDirectory: hadPlugins
            )

            do {
                try applyCoreFiles(manifest, contentRoot: prepared.contentRoot)
                try patchInfoVersion(plan.newVersion, build: manifest.build, semver: manifest.semver!)
                if signApp { try signAndVerify() }

                for (index, package) in pluginPackages.enumerated() {
                    let spec = (manifest.plugins ?? [])[index]
                    let target = prepared.contentRoot.appendingPathComponent(spec.source)
                    guard fileManager.fileExists(atPath: target.path) else {
                        throw UpdateError.applyFailed("插件源文件消失：\(spec.source)")
                    }
                    try installPlugin(package)
                }
                for id in manifest.removePlugins ?? [] {
                    try removePlugin(id)
                }
                try applyMigrations(manifest)
                refreshPlugins()

                let isMajor = plan.isMajor
                if isMajor {
                    try? fileManager.removeItem(at: rollbackDirectory)
                    try fileManager.removeItem(at: snapshot)
                } else {
                    try? fileManager.removeItem(at: rollbackDirectory)
                    try fileManager.moveItem(at: snapshot, to: rollbackDirectory)
                }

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
                saveState(state)
                return state
            } catch {
                try? restoreSnapshot(
                    appURL: snapshot.appendingPathComponent("app", isDirectory: true),
                    pluginsURL: hadPlugins ? snapshot.appendingPathComponent("plugins", isDirectory: true) : nil,
                    record: record,
                    snapshotURL: snapshot
                )
                refreshPlugins()
                try? fileManager.removeItem(at: snapshot)
                if let updateError = error as? UpdateError { throw updateError }
                throw UpdateError.applyFailed(error.localizedDescription)
            }
        } catch let error as UpdateError {
            try? fileManager.removeItem(at: snapshot)
            throw error
        } catch {
            try? fileManager.removeItem(at: snapshot)
            throw UpdateError.applyFailed(error.localizedDescription)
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
                throw UpdateError.applyFailed("目标越界：\(spec.target)")
            }
            let parent = target.deletingLastPathComponent()
            try fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
            let temp = parent.appendingPathComponent(".update-\(UUID().uuidString)")
            try? fileManager.removeItem(at: temp)
            try fileManager.copyItem(at: source, to: temp)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: target.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { throw UpdateError.applyFailed("目标不是文件：\(spec.target)") }
                try fileManager.removeItem(at: target)
            }
            try fileManager.moveItem(at: temp, to: target)
            let executable = spec.executable == true
                || spec.target.contains("/Contents/MacOS/")
                || spec.target.hasSuffix(".dylib")
            try fileManager.setAttributes([.posixPermissions: executable ? 0o755 : 0o644], ofItemAtPath: target.path)
        }
    }

    private func patchInfoVersion(_ version: String, build: Int?, semver: SemVer) throws {
        let buildString = String(build ?? (semver.major * 10000 + semver.minor * 100 + semver.patch))
        // 只改主 App。helper 的 Info.plist 只随 Agent 更新包 payload 一起变化：
        // ad-hoc 签名下改 helper Info 会改它的 cdhash，导致辅助功能 TCC 授权静默失效。
        let url = appInfoURL
        guard fileManager.fileExists(atPath: url.path) else { return }
        let data = try Data(contentsOf: url)
        guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw UpdateError.applyFailed("Info.plist 无法解析：\(url.path)")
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
            throw UpdateError.invalidManifest("迁移文件路径不安全：\(relative)")
        }
        let url = supportDirectory.appendingPathComponent(relative).standardizedFileURL
        guard url.path.hasPrefix(supportDirectory.standardizedFileURL.path + "/") else {
            throw UpdateError.invalidManifest("迁移文件路径越界：\(relative)")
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

    private func applyDefaultsMigration(_ migration: UpdateMigration) throws {
        switch migration.op {
        case .set:
            guard let key = migration.key, let value = migration.value else {
                throw UpdateError.invalidManifest("defaults set 缺少参数")
            }
            defaults?.set(value.anyValue, forKey: key)
        case .remove:
            guard let key = migration.key else { throw UpdateError.invalidManifest("defaults remove 缺少 key") }
            defaults?.removeObject(forKey: key)
        case .rename:
            guard let from = migration.from, let to = migration.to else {
                throw UpdateError.invalidManifest("defaults rename 缺少参数")
            }
            if let value = defaults?.object(forKey: from) {
                defaults?.set(value, forKey: to)
                defaults?.removeObject(forKey: from)
            }
        }
    }

    private func applyJSONMigration(_ migration: UpdateMigration) throws {
        guard let file = migration.file else { throw UpdateError.invalidManifest("缺少迁移文件") }
        let url = try migrationFileURL(file)
        var root: [String: Any] = [:]
        if fileManager.fileExists(atPath: url.path) {
            let data = try Data(contentsOf: url)
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw UpdateError.applyFailed("\(file) 不是 JSON 对象")
            }
            root = object
        } else if migration.op != .set {
            throw UpdateError.applyFailed("迁移文件不存在：\(file)")
        }

        switch migration.op {
        case .set:
            guard let path = migration.path, let value = migration.value else {
                throw UpdateError.invalidManifest("json set 缺少参数")
            }
            root = Self.setJSON(root, path: path.split(separator: ".").map(String.init), value: value.anyValue)
        case .remove:
            guard let path = migration.path else { throw UpdateError.invalidManifest("json remove 缺少 path") }
            root = Self.removeJSON(root, path: path.split(separator: ".").map(String.init))
        case .rename:
            guard let from = migration.from, let to = migration.to else {
                throw UpdateError.invalidManifest("json rename 缺少参数")
            }
            let fromParts = from.split(separator: ".").map(String.init)
            let toParts = to.split(separator: ".").map(String.init)
            if let value = Self.valueJSON(root, path: fromParts) {
                root = Self.setJSON(root, path: toParts, value: value)
                root = Self.removeJSON(root, path: fromParts)
            }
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

    private static func setJSON(_ root: [String: Any], path: [String], value: Any) -> [String: Any] {
        guard let first = path.first else { return root }
        var result = root
        if path.count == 1 {
            result[first] = value
        } else {
            let child = result[first] as? [String: Any] ?? [:]
            result[first] = setJSON(child, path: Array(path.dropFirst()), value: value)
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
        let state = loadState()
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
        let pluginsSnapshot = rollbackDirectory.appendingPathComponent("plugins", isDirectory: true)

        do {
            try restoreAppBundle(from: snapshotApp)
            try restorePlugins(from: pluginsSnapshot, record: record)
            try restoreMigrations(record, from: rollbackDirectory)
            if signApp { try signAndVerify() }
            refreshPlugins()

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
            try? fileManager.removeItem(at: rollbackDirectory)
            saveState(updated)
            return updated
        } catch let error as UpdateError {
            throw UpdateError.rollbackFailed(error.localizedDescription)
        } catch {
            throw UpdateError.rollbackFailed(error.localizedDescription)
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
        try? fileManager.removeItem(at: temp)
        let sourceExists = fileManager.fileExists(atPath: source.path)
        if record.hadPluginsDirectory, !sourceExists {
            throw UpdateError.rollbackFailed("插件备份缺失")
        }
        if sourceExists {
            try fileManager.copyItem(at: source, to: temp)
        }
        if fileManager.fileExists(atPath: pluginsDirectory.path) {
            try fileManager.removeItem(at: pluginsDirectory)
        }
        if sourceExists {
            try fileManager.moveItem(at: temp, to: pluginsDirectory)
        }
    }

    private func restoreMigrations(_ record: UpdateRollbackRecord, from snapshotRoot: URL) throws {
        if !record.defaultsKeys.isEmpty {
            let plistURL = snapshotRoot.appendingPathComponent("migrations/defaults.plist")
            if let data = try? Data(contentsOf: plistURL),
               let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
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
        }
        for file in record.jsonFiles {
            let url = try migrationFileURL(file)
            let snapshot = snapshotRoot.appendingPathComponent("migrations/files").appendingPathComponent(file)
            if record.existedFiles.contains(file), fileManager.fileExists(atPath: snapshot.path) {
                try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fileManager.removeItem(at: url)
                try fileManager.copyItem(at: snapshot, to: url)
            } else {
                try? fileManager.removeItem(at: url)
            }
        }
    }

    // MARK: - Signing

    private func signAndVerify() throws {
        // ad-hoc 下必须显式固定 designated requirement，否则 TCC 仍绑定 cdhash；
        // 外层 App 不带 --deep 重签，避免覆盖 helper 已嵌入的 identifier 规则。
        let helper = appBundle.appendingPathComponent("Contents/Library/Helper/ToolboxAgent.app")
        if fileManager.fileExists(atPath: helper.path) {
            try runCodesign([
                "--force", "--sign", "-", "--timestamp=none",
                "--requirements", "=designated => identifier \"local.toolbox.agent\"",
                helper.path,
            ])
        }
        try runCodesign([
            "--force", "--sign", "-", "--timestamp=none",
            "--requirements", "=designated => identifier \"local.toolbox.main\"",
            appBundle.path,
        ])
        try runCodesign(["--verify", "--deep", "--strict", appBundle.path])
    }

    private func runCodesign(_ arguments: [String]) throws {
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
            throw UpdateError.applyFailed("codesign 失败：\(String(decoding: data, as: UTF8.self))")
        }
    }
}
