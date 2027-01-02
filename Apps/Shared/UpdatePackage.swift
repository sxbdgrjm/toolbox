import CryptoKit
import Foundation

// MARK: - SemVer

struct SemVer: Equatable, Comparable, Hashable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int
    /// Beta 序号；稳定版为 nil。仅接受 `beta.01` 到 `beta.99` 两位数字。
    let beta: Int?

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2 else { return nil }
        let core = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard core.count == 3,
              core.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
              let major = Int(core[0]), let minor = Int(core[1]), let patch = Int(core[2]),
              major >= 0, minor >= 0, patch >= 0 else { return nil }
        var beta: Int?
        if parts.count == 2 {
            let suffix = parts[1]
            let betaParts = suffix.split(separator: ".", omittingEmptySubsequences: false)
            guard betaParts.count == 2,
                  betaParts[0] == "beta",
                  betaParts[1].count == 2,
                  betaParts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(betaParts[1]),
                  (1...99).contains(number) else { return nil }
            beta = number
        }
        self.major = major
        self.minor = minor
        self.patch = patch
        self.beta = beta
    }

    var isBeta: Bool { beta != nil }

    var description: String {
        if let beta {
            return "\(major).\(minor).\(patch)-beta.\(String(format: "%02d", beta))"
        }
        return "\(major).\(minor).\(patch)"
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if (lhs.major, lhs.minor, lhs.patch) != (rhs.major, rhs.minor, rhs.patch) {
            return (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
        }
        switch (lhs.beta, rhs.beta) {
        case (nil, nil):
            return false
        case (nil, _):
            // 同核心版本的正式版高于一切 Beta。
            return false
        case (_, nil):
            return true
        case let (left?, right?):
            return left < right
        }
    }
}

// MARK: - JSON value used by declarative migrations

indirect enum UpdateValue: Codable, Equatable, Hashable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([UpdateValue])
    case object([String: UpdateValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([UpdateValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: UpdateValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "不支持的迁移值")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    var anyValue: Any {
        switch self {
        case .string(let value): return value
        case .number(let value): return value
        case .bool(let value): return value
        case .null: return NSNull()
        case .array(let value): return value.map(\.anyValue)
        case .object(let value): return value.mapValues(\.anyValue)
        }
    }
}

// MARK: - Update package manifest

struct UpdateFileSpec: Codable, Hashable {
    let source: String
    let target: String
    let sha256: String
    var executable: Bool?
}

struct UpdatePluginSpec: Codable, Hashable {
    let source: String
    let sha256: String
}

struct UpdateMigration: Codable, Hashable {
    enum Target: String, Codable {
        case defaults
        case json
    }

    enum Op: String, Codable {
        case set
        case remove
        case rename
    }

    let target: Target
    let op: Op
    var key: String?
    var path: String?
    var file: String?
    var from: String?
    var to: String?
    var value: UpdateValue?
}

struct UpdateManifest: Codable, Hashable {
    static let formatName = "toolbox-update"
    static let supportedFormatVersion = 1

    let format: String
    let formatVersion: Int
    let version: String
    var build: Int?
    var name: String
    var notes: String?
    var createdAt: String?
    var minVersion: String?
    var files: [UpdateFileSpec]?
    var plugins: [UpdatePluginSpec]?
    var removePlugins: [String]?
    var migrations: [UpdateMigration]?

    var semver: SemVer? { SemVer(version) }
}

struct PreparedUpdatePackage {
    let manifest: UpdateManifest
    let stagingRoot: URL
    let contentRoot: URL
    let fileCount: Int
    let totalBytes: Int
}

enum UpdateError: LocalizedError {
    case package(String)
    case invalidManifest(String)
    case incompatible(String)
    case noRollback
    case applyFailed(String)
    case rollbackFailed(String)

    var errorDescription: String? {
        switch self {
        case .package(let message): return L10n.format("升级包无效：%@", L10n.t(message))
        case .invalidManifest(let message): return L10n.format("升级包清单无效：%@", L10n.t(message))
        case .incompatible(let message): return L10n.t(message)
        case .noRollback: return L10n.t("当前没有可回滚的更新")
        case .applyFailed(let message): return L10n.format("更新失败：%@", L10n.t(message))
        case .rollbackFailed(let message): return L10n.format("回滚失败：%@", L10n.t(message))
        }
    }
}

enum UpdatePackage {
    static let maxArchiveBytes = 200 * 1024 * 1024
    static let maxExtractedBytes = 500 * 1024 * 1024
    static let maxEntries = 5000

    static func isZip(_ url: URL) -> Bool {
        PluginPackage.isZip(url)
    }

    /// 根据压缩包根目录（或唯一顶层目录）是否有 update.json 区分升级包与插件包。
    static func looksLikeUpdate(_ url: URL) -> Bool {
        guard let entries = try? unzipEntries(url) else { return false }
        let meaningful = entries.filter { !isMetadataEntry($0) }
        let hasUpdate = meaningful.contains { entry in
            let parts = entry.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
            return parts.count <= 2 && parts.last == "update.json"
        }
        let hasPlugin = meaningful.contains { entry in
            let parts = entry.replacingOccurrences(of: "\\", with: "/").split(separator: "/")
            return parts.count <= 2 && parts.last == "plugin.json"
        }
        return hasUpdate && !hasPlugin
    }

    static func prepare(from url: URL) throws -> PreparedUpdatePackage {
        guard isZip(url) else { throw UpdateError.package("不是 zip") }
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize <= maxArchiveBytes else {
            throw UpdateError.package(L10n.format("压缩包超过 %@MB", String(maxArchiveBytes / 1024 / 1024)))
        }

        let entries = try unzipEntries(url)
        // __MACOSX / .DS_Store 是 Finder 压缩产生的元数据，不计入条目上限；但路径安全检查仍覆盖它们。
        let countedEntries = entries.filter { !isMetadataEntry($0) }
        guard countedEntries.count <= maxEntries else { throw UpdateError.package(L10n.format("文件数超过 %@", String(maxEntries))) }
        for entry in entries {
            let normalized = entry.replacingOccurrences(of: "\\", with: "/")
            let components = (normalized as NSString).pathComponents
            guard !normalized.isEmpty,
                  !normalized.hasPrefix("/"),
                  !components.contains("..") else {
                throw UpdateError.package(L10n.format("包含不安全路径：%@", entry))
            }
        }
        // 先按 unzip -l 的汇总校验解压后总字节，再解压，避免先写满磁盘才发现超限。
        let total = try unzipTotalBytes(url)
        guard total <= maxExtractedBytes else {
            throw UpdateError.package(L10n.format("解压后超过 %@MB", String(maxExtractedBytes / 1024 / 1024)))
        }

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-update-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            let raw = staging.appendingPathComponent("raw", isDirectory: true)
            try unzip(url, to: raw)
            let (content, count, bytes) = try inspectExtractedTree(raw)
            let manifestURL = content.appendingPathComponent("update.json")
            guard FileManager.default.fileExists(atPath: manifestURL.path) else {
                throw UpdateError.package("根目录缺少 update.json")
            }
            let data = try Data(contentsOf: manifestURL)
            let manifest: UpdateManifest
            do {
                manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
            } catch {
                throw UpdateError.invalidManifest("update.json 无法解析")
            }
            try validate(manifest, contentRoot: content)
            return PreparedUpdatePackage(
                manifest: manifest,
                stagingRoot: staging,
                contentRoot: content,
                fileCount: count,
                totalBytes: bytes
            )
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
    }

    static func cleanup(_ prepared: PreparedUpdatePackage) {
        try? FileManager.default.removeItem(at: prepared.stagingRoot)
    }

    static func validate(_ manifest: UpdateManifest, contentRoot: URL) throws {
        guard manifest.format == UpdateManifest.formatName else {
            throw UpdateError.invalidManifest(L10n.format("format 必须是 %@", UpdateManifest.formatName))
        }
        guard manifest.formatVersion == UpdateManifest.supportedFormatVersion else {
            throw UpdateError.invalidManifest("不支持的 formatVersion")
        }
        guard let semver = manifest.semver else {
            throw UpdateError.invalidManifest("version 必须是 x.y.z 或 x.y.z-beta.xx")
        }
        guard semver.major >= 1 else {
            throw UpdateError.invalidManifest("version 主版本必须 >= 1")
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw UpdateError.invalidManifest("name 不能为空")
        }
        if let min = manifest.minVersion, SemVer(min) == nil {
            throw UpdateError.invalidManifest("minVersion 必须是 x.y.z 或 x.y.z-beta.xx")
        }
        if let build = manifest.build, build <= 0 {
            throw UpdateError.invalidManifest("build 必须为正整数")
        }

        // 同一目标可能因大小写 / Unicode 规范化 / 冗余分隔符而在 APFS 上指向同一文件，按规范化键验重。
        var targets = Set<String>()
        for file in manifest.files ?? [] {
            guard isSafeRelative(file.source), isSafeRelative(file.target) else {
                throw UpdateError.invalidManifest("files 路径不安全")
            }
            guard file.target.hasPrefix("Contents/") else {
                throw UpdateError.invalidManifest(L10n.format("core 文件目标必须位于 Contents/ 内：%@", file.target))
            }
            guard !file.target.hasPrefix("Contents/_CodeSignature/") else {
                throw UpdateError.invalidManifest("不能更新代码签名目录")
            }
            guard let targetKey = normalizedTargetKey(file.target) else {
                throw UpdateError.invalidManifest(L10n.format("target 路径无效：%@", file.target))
            }
            guard targets.insert(targetKey).inserted else {
                throw UpdateError.invalidManifest(L10n.format("重复的 target：%@", file.target))
            }
            try requireFile(source: file.source, contentRoot: contentRoot, sha256: file.sha256)
        }

        var pluginIDs = Set<String>()
        for plugin in manifest.plugins ?? [] {
            guard isSafeRelative(plugin.source), plugin.source.lowercased().hasSuffix(".zip") else {
                throw UpdateError.invalidManifest("plugins.source 必须是 zip 相对路径")
            }
            let url = try requireFile(source: plugin.source, contentRoot: contentRoot, sha256: plugin.sha256)
            do {
                let prepared = try PluginPackage.prepare(from: url)
                defer { PluginPackage.cleanup(prepared) }
                guard prepared.manifest.postInstall == nil else {
                    throw UpdateError.invalidManifest(L10n.format("升级包内插件不能带 postInstall 脚本（%@）", prepared.manifest.id))
                }
                guard pluginIDs.insert(prepared.manifest.id).inserted else {
                    throw UpdateError.invalidManifest(L10n.format("升级包内插件 id 重复：%@", prepared.manifest.id))
                }
            } catch let error as UpdateError {
                throw error
            } catch {
                throw UpdateError.invalidManifest(L10n.format("插件包无效（%@）：%@", plugin.source, error.localizedDescription))
            }
        }

        var removedIDs = Set<String>()
        for id in manifest.removePlugins ?? [] {
            guard id.range(of: #"^[a-z0-9]+(\.[a-z0-9_-]+)+$"#, options: .regularExpression) != nil else {
                throw UpdateError.invalidManifest(L10n.format("removePlugins id 无效：%@", id))
            }
            guard removedIDs.insert(id).inserted else {
                throw UpdateError.invalidManifest(L10n.format("removePlugins id 重复：%@", id))
            }
            if pluginIDs.contains(id) {
                throw UpdateError.invalidManifest(L10n.format("同一插件不能同时更新和移除：%@", id))
            }
        }

        for migration in manifest.migrations ?? [] {
            try validate(migration)
        }
    }

    static func validate(_ migration: UpdateMigration) throws {
        switch migration.target {
        case .defaults:
            switch migration.op {
            case .set:
                guard let key = migration.key, !key.isEmpty, let value = migration.value else {
                    throw UpdateError.invalidManifest("defaults set 需要 key 和 value")
                }
                guard isAllowedDefaultsKey(key) else {
                    throw UpdateError.invalidManifest(L10n.format("defaults 迁移不允许修改键：%@（仅允许 update.* 与 module.*）", key))
                }
                guard PropertyListSerialization.propertyList(value.anyValue, isValidFor: .binary) else {
                    throw UpdateError.invalidManifest(L10n.t("defaults set 只支持属性列表值，数组或对象中也不能含 null"))
                }
            case .remove:
                guard let key = migration.key, !key.isEmpty else {
                    throw UpdateError.invalidManifest("defaults remove 需要 key")
                }
                guard isAllowedDefaultsKey(key) else {
                    throw UpdateError.invalidManifest(L10n.format("defaults 迁移不允许修改键：%@（仅允许 update.* 与 module.*）", key))
                }
            case .rename:
                guard let from = migration.from, let to = migration.to, !from.isEmpty, !to.isEmpty else {
                    throw UpdateError.invalidManifest("defaults rename 需要 from 和 to")
                }
                guard isAllowedDefaultsKey(from), isAllowedDefaultsKey(to) else {
                    throw UpdateError.invalidManifest(L10n.format("defaults 迁移不允许修改键：%@ → %@（仅允许 update.* 与 module.*）", from, to))
                }
                // 04：defaults 按完整键名比较；同名 rename 会先写后删，直接拒绝。
                guard from != to else {
                    throw UpdateError.invalidManifest(L10n.format("defaults rename 的源与目标不能相同：%@", from))
                }
            }
        case .json:
            guard let file = migration.file, isSafeRelative(file), file.lowercased().hasSuffix(".json") else {
                throw UpdateError.invalidManifest("json 迁移需要安全的 .json 文件路径")
            }
            switch migration.op {
            case .set:
                guard let path = migration.path, migration.value != nil else {
                    throw UpdateError.invalidManifest("json set 需要 path 和 value")
                }
                _ = try jsonPathComponents(path)
            case .remove:
                guard let path = migration.path else {
                    throw UpdateError.invalidManifest("json remove 需要 path")
                }
                _ = try jsonPathComponents(path)
            case .rename:
                guard let from = migration.from, let to = migration.to else {
                    throw UpdateError.invalidManifest("json rename 需要 from 和 to 路径")
                }
                let fromParts = try jsonPathComponents(from)
                let toParts = try jsonPathComponents(to)
                // 04：按路径段检查同名、祖先、后代重叠；`a` 与 `ab` 等仅字符串前缀相同的独立键仍可迁移。
                guard !jsonPathsOverlap(fromParts, toParts) else {
                    throw UpdateError.invalidManifest(L10n.format("json rename 的源与目标路径重叠：%@ → %@", from, to))
                }
            }
        }
    }

    // MARK: helpers

    /// 04：两条 JSON 路径段是否相同或存在祖先/后代关系。
    static func jsonPathsOverlap(_ a: [String], _ b: [String]) -> Bool {
        let shared = min(a.count, b.count)
        guard shared > 0 else { return false }
        return Array(a.prefix(shared)) == Array(b.prefix(shared))
    }

    static func isSafeRelative(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\"), !path.hasSuffix("/") else { return false }
        let components = path.split(separator: "/", omittingEmptySubsequences: false)
        return components.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    /// 目标路径的规范化键：折叠冗余分隔符、Unicode NFC、大小写不敏感，用于 APFS 上的目标去重。
    static func normalizedTargetKey(_ raw: String) -> String? {
        let unified = raw.replacingOccurrences(of: "\\", with: "/")
        guard !unified.isEmpty, !unified.hasPrefix("/") else { return nil }
        var parts: [String] = []
        for piece in unified.split(separator: "/", omittingEmptySubsequences: false) {
            let component = String(piece)
            if component == "." { continue }
            if component.isEmpty || component == ".." { return nil }
            parts.append(component)
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: "/")
            .precomposedStringWithCanonicalMapping
            .lowercased()
    }

    /// defaults 迁移可写键白名单：只允许更新器自有命名空间与模块开关键。
    /// 明确拒绝安全 / 凭据相关键（plugin.*.trusted、ai.*、launchAtLogin 等）。
    static func isAllowedDefaultsKey(_ key: String) -> Bool {
        guard key.hasPrefix("update.") || key.hasPrefix("module.") else { return false }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        return key.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// JSON 迁移 path 的分隔规则：以 "." 分隔对象键，禁止空段、前导/尾随点、`..`、反斜杠与 `//`。
    /// 键名本身含 "." 无法表达（不支持转义 / 数组下标）。
    static func jsonPathComponents(_ raw: String) throws -> [String] {
        guard !raw.isEmpty else {
            throw UpdateError.invalidManifest(L10n.t("json path 不能为空"))
        }
        guard !raw.hasPrefix("."), !raw.hasSuffix("."), !raw.contains(".."),
              !raw.contains("\\"), !raw.contains("//") else {
            throw UpdateError.invalidManifest(L10n.format("json path 无效：%@", raw))
        }
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard parts.allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            throw UpdateError.invalidManifest(L10n.format("json path 含空段：%@", raw))
        }
        return parts
    }

    /// zip 内由 Finder / 归档工具产生的元数据：`__MACOSX/` 子树与 `.DS_Store`。
    static func isMetadataEntry(_ entry: String) -> Bool {
        let parts = entry.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        if parts.contains("__MACOSX") { return true }
        if parts.last == ".DS_Store" { return true }
        return false
    }

    @discardableResult
    private static func requireFile(source: String, contentRoot: URL, sha256: String) throws -> URL {
        let url = contentRoot.appendingPathComponent(source).standardizedFileURL
        let root = contentRoot.standardizedFileURL.path
        guard url.path.hasPrefix(root + "/") else {
            throw UpdateError.invalidManifest(L10n.format("source 越界：%@", source))
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw UpdateError.invalidManifest(L10n.format("缺少文件：%@", source))
        }
        guard sha256.count == 64, sha256.allSatisfy({ $0.isHexDigit }) else {
            throw UpdateError.invalidManifest(L10n.format("sha256 格式错误：%@", source))
        }
        let actual = try sha256Hex(of: url)
        guard actual.lowercased() == sha256.lowercased() else {
            throw UpdateError.invalidManifest(L10n.format("文件哈希不匹配：%@", source))
        }
        return url
    }

    static func sha256Hex(of url: URL) throws -> String {
        let data = try Data(contentsOf: url)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: zip 安全解压（与插件包相同的边界）

    private static func inspectExtractedTree(_ raw: URL) throws -> (URL, Int, Int) {
        var content = raw
        if !raw.appendingPathComponent("update.json").exists {
            let allChildren = (try? FileManager.default.contentsOfDirectory(
                at: raw,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            // Finder 压缩会在顶层附带 __MACOSX；忽略它和 .DS_Store 后再判断唯一内容目录。
            let children = allChildren.filter {
                $0.lastPathComponent != "__MACOSX" && $0.lastPathComponent != ".DS_Store"
            }
            if children.count == 1,
               let only = children.first,
               (try? only.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                content = only
            }
        }

        var fileCount = 0
        var totalBytes = 0
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey]
        guard let enumerator = FileManager.default.enumerator(
            at: content,
            includingPropertiesForKeys: keys,
            options: []
        ) else { throw UpdateError.package("无法遍历解压目录") }
        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                throw UpdateError.package(L10n.format("包含符号链接：%@", fileURL.lastPathComponent))
            }
            // __MACOSX / .DS_Store 不计入文件数与解压字节；其余所有安全检查照常执行。
            let relative = fileURL.standardizedFileURL.pathComponents
                .dropFirst(content.standardizedFileURL.pathComponents.count)
            if relative.contains("__MACOSX") || fileURL.lastPathComponent == ".DS_Store" { continue }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else { throw UpdateError.package("包含特殊文件") }
            fileCount += 1
            totalBytes += values.fileSize ?? 0
        }
        guard totalBytes <= maxExtractedBytes else { throw UpdateError.package("解压后过大") }
        return (content, fileCount, totalBytes)
    }

    private static func unzipEntries(_ url: URL) throws -> [String] {
        let output = try runUnzip(["-Z1", url.path])
        return output.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    }

    /// 读取 `unzip -l` 末行汇总：格式是 `<解压总字节> <文件数> files`，字节数在第一个字段，
    /// 倒数第二个字段只是文件数（不能用来做体积上限）。
    static func unzipTotalBytes(_ url: URL) throws -> Int {
        let output = try runUnzip(["-l", url.path])
        for line in output.split(separator: "\n").reversed() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 3,
               (parts.last == "files" || parts.last == "file"),
               let total = Int(parts[parts.count - 3]) {
                return total
            }
        }
        throw UpdateError.package("无法读取解压大小")
    }

    private static func unzip(_ url: URL, to destination: URL) throws {
        _ = try runUnzip(["-q", "-o", url.path, "-d", destination.path])
    }

    private static func runUnzip(_ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                throw UpdateError.package(output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return output
        } catch let error as UpdateError {
            throw error
        } catch {
            throw UpdateError.package(error.localizedDescription)
        }
    }
}

private extension URL {
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}
