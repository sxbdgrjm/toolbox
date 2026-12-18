import CryptoKit
import Foundation

// MARK: - SemVer

struct SemVer: Equatable, Comparable, Hashable, CustomStringConvertible {
    let major: Int
    let minor: Int
    let patch: Int

    init?(_ raw: String) {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }),
              let major = Int(parts[0]), let minor = Int(parts[1]), let patch = Int(parts[2]),
              major >= 0, minor >= 0, patch >= 0 else { return nil }
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    var description: String { "\(major).\(minor).\(patch)" }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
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
        case .package(let message): return "升级包无效：\(message)"
        case .invalidManifest(let message): return "升级包清单无效：\(message)"
        case .incompatible(let message): return message
        case .noRollback: return "当前没有可回滚的更新"
        case .applyFailed(let message): return "更新失败：\(message)"
        case .rollbackFailed(let message): return "回滚失败：\(message)"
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
        let hasUpdate = entries.contains { entry in
            let parts = entry.split(separator: "/")
            return parts.count <= 2 && parts.last == "update.json"
        }
        let hasPlugin = entries.contains { entry in
            let parts = entry.split(separator: "/")
            return parts.count <= 2 && parts.last == "plugin.json"
        }
        return hasUpdate && !hasPlugin
    }

    static func prepare(from url: URL) throws -> PreparedUpdatePackage {
        guard isZip(url) else { throw UpdateError.package("不是 zip") }
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize <= maxArchiveBytes else {
            throw UpdateError.package("压缩包超过 \(maxArchiveBytes / 1024 / 1024)MB")
        }

        let entries = try unzipEntries(url)
        guard entries.count <= maxEntries else { throw UpdateError.package("文件数超过 \(maxEntries)") }
        for entry in entries {
            let normalized = entry.replacingOccurrences(of: "\\", with: "/")
            let components = (normalized as NSString).pathComponents
            guard !normalized.isEmpty,
                  !normalized.hasPrefix("/"),
                  !components.contains("..") else {
                throw UpdateError.package("包含不安全路径：\(entry)")
            }
        }
        let total = try unzipTotalBytes(url)
        guard total <= maxExtractedBytes else {
            throw UpdateError.package("解压后超过 \(maxExtractedBytes / 1024 / 1024)MB")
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
            throw UpdateError.invalidManifest("format 必须是 \(UpdateManifest.formatName)")
        }
        guard manifest.formatVersion == UpdateManifest.supportedFormatVersion else {
            throw UpdateError.invalidManifest("不支持的 formatVersion")
        }
        guard let semver = manifest.semver else {
            throw UpdateError.invalidManifest("version 必须是 x.y.z")
        }
        guard semver.major >= 1 else {
            throw UpdateError.invalidManifest("version 主版本必须 >= 1")
        }
        guard !manifest.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw UpdateError.invalidManifest("name 不能为空")
        }
        if let min = manifest.minVersion, SemVer(min) == nil {
            throw UpdateError.invalidManifest("minVersion 必须是 x.y.z")
        }
        if let build = manifest.build, build <= 0 {
            throw UpdateError.invalidManifest("build 必须为正整数")
        }

        var targets = Set<String>()
        for file in manifest.files ?? [] {
            guard isSafeRelative(file.source), isSafeRelative(file.target) else {
                throw UpdateError.invalidManifest("files 路径不安全")
            }
            guard file.target.hasPrefix("Contents/") else {
                throw UpdateError.invalidManifest("core 文件目标必须位于 Contents/ 内：\(file.target)")
            }
            guard !file.target.hasPrefix("Contents/_CodeSignature/") else {
                throw UpdateError.invalidManifest("不能更新代码签名目录")
            }
            guard targets.insert(file.target).inserted else {
                throw UpdateError.invalidManifest("重复的 target：\(file.target)")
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
                    throw UpdateError.invalidManifest("升级包内插件不能带 postInstall 脚本（\(prepared.manifest.id)）")
                }
                guard pluginIDs.insert(prepared.manifest.id).inserted else {
                    throw UpdateError.invalidManifest("升级包内插件 id 重复：\(prepared.manifest.id)")
                }
            } catch let error as UpdateError {
                throw error
            } catch {
                throw UpdateError.invalidManifest("插件包无效（\(plugin.source)）：\(error.localizedDescription)")
            }
        }

        var removedIDs = Set<String>()
        for id in manifest.removePlugins ?? [] {
            guard id.range(of: #"^[a-z0-9]+(\.[a-z0-9_-]+)+$"#, options: .regularExpression) != nil else {
                throw UpdateError.invalidManifest("removePlugins id 无效：\(id)")
            }
            guard removedIDs.insert(id).inserted else {
                throw UpdateError.invalidManifest("removePlugins id 重复：\(id)")
            }
            if pluginIDs.contains(id) {
                throw UpdateError.invalidManifest("同一插件不能同时更新和移除：\(id)")
            }
        }

        for migration in manifest.migrations ?? [] {
            try validate(migration)
        }
    }

    static func validate(_ migration: UpdateMigration) throws {
        func validPath(_ path: String) -> Bool {
            !path.isEmpty && !path.hasPrefix(".") && !path.contains("..")
                && !path.contains("//") && !path.contains("\\")
        }
        switch migration.target {
        case .defaults:
            switch migration.op {
            case .set:
                guard let key = migration.key, !key.isEmpty, migration.value != nil else {
                    throw UpdateError.invalidManifest("defaults set 需要 key 和 value")
                }
                if case .null? = migration.value {
                    throw UpdateError.invalidManifest("defaults set 的 value 不能为 null")
                }
            case .remove:
                guard let key = migration.key, !key.isEmpty else {
                    throw UpdateError.invalidManifest("defaults remove 需要 key")
                }
            case .rename:
                guard let from = migration.from, let to = migration.to, !from.isEmpty, !to.isEmpty else {
                    throw UpdateError.invalidManifest("defaults rename 需要 from 和 to")
                }
            }
        case .json:
            guard let file = migration.file, isSafeRelative(file), file.lowercased().hasSuffix(".json") else {
                throw UpdateError.invalidManifest("json 迁移需要安全的 .json 文件路径")
            }
            switch migration.op {
            case .set:
                guard let path = migration.path, validPath(path), migration.value != nil else {
                    throw UpdateError.invalidManifest("json set 需要 path 和 value")
                }
            case .remove:
                guard let path = migration.path, validPath(path) else {
                    throw UpdateError.invalidManifest("json remove 需要 path")
                }
            case .rename:
                guard let from = migration.from, let to = migration.to,
                      validPath(from), validPath(to) else {
                    throw UpdateError.invalidManifest("json rename 需要 from 和 to 路径")
                }
            }
        }
    }

    // MARK: helpers

    static func isSafeRelative(_ path: String) -> Bool {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\\") else { return false }
        let components = (path as NSString).pathComponents
        return !components.contains("..") && !components.contains(".")
    }

    @discardableResult
    private static func requireFile(source: String, contentRoot: URL, sha256: String) throws -> URL {
        let url = contentRoot.appendingPathComponent(source).standardizedFileURL
        let root = contentRoot.standardizedFileURL.path
        guard url.path.hasPrefix(root + "/") else {
            throw UpdateError.invalidManifest("source 越界：\(source)")
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else {
            throw UpdateError.invalidManifest("缺少文件：\(source)")
        }
        guard sha256.count == 64, sha256.allSatisfy({ $0.isHexDigit }) else {
            throw UpdateError.invalidManifest("sha256 格式错误：\(source)")
        }
        let actual = try sha256Hex(of: url)
        guard actual.lowercased() == sha256.lowercased() else {
            throw UpdateError.invalidManifest("文件哈希不匹配：\(source)")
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
            let children = (try? FileManager.default.contentsOfDirectory(
                at: raw,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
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
                throw UpdateError.package("包含符号链接：\(fileURL.lastPathComponent)")
            }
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

    private static func unzipTotalBytes(_ url: URL) throws -> Int {
        let output = try runUnzip(["-l", url.path])
        for line in output.split(separator: "\n").reversed() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 2, parts.last == "files" || parts.last == "file",
               let total = Int(parts[parts.count - 2]) {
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
