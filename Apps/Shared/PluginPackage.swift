import Foundation

struct PreparedPluginPackage {
    let manifest: PluginManifest
    /// 解压临时目录的根，清理时用。
    let stagingRoot: URL
    /// 插件内容目录（plugin.json 所在目录）。
    let contentRoot: URL
    let fileCount: Int
    let totalBytes: Int

    var hasPostInstall: Bool { manifest.postInstall != nil }
}

enum PluginPackageError: LocalizedError {
    case notAZip
    case tooLarge
    case tooManyEntries
    case unsafePath(String)
    case missingManifest
    case missingNative(String)
    case unzipFailed(String)
    case symlinkFound(String)

    var errorDescription: String? {
        switch self {
        case .notAZip: return "不是有效的 zip 包"
        case .tooLarge: return "插件包过大（上限 50MB / 解压 100MB）"
        case .tooManyEntries: return "插件包文件数超过 2000"
        case .unsafePath(let path): return "插件包含不安全路径：\(path)"
        case .missingManifest: return "插件包根目录缺少 plugin.json"
        case .missingNative(let path): return "插件包缺少原生 dylib：\(path)"
        case .unzipFailed(let message): return "解压失败：\(message)"
        case .symlinkFound(let path): return "插件包包含符号链接：\(path)"
        }
    }
}

enum PluginPackage {
    static let maxArchiveBytes = 50 * 1024 * 1024
    static let maxExtractedBytes = 100 * 1024 * 1024
    static let maxEntries = 2000

    static func isZip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: 4)) ?? Data()
        return isZip(data: data)
    }

    static func isZip(data: Data) -> Bool {
        data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B
            && data[2] == 0x03 && data[3] == 0x04
    }

    static func prepare(from url: URL) throws -> PreparedPluginPackage {
        let fileSize = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard fileSize <= maxArchiveBytes else { throw PluginPackageError.tooLarge }

        let entries = try unzipEntries(url)
        guard entries.count <= maxEntries else { throw PluginPackageError.tooManyEntries }
        for entry in entries {
            let normalized = entry.replacingOccurrences(of: "\\", with: "/")
            let components = (normalized as NSString).pathComponents
            guard !normalized.isEmpty,
                  !normalized.hasPrefix("/"),
                  !components.contains("..") else {
                throw PluginPackageError.unsafePath(entry)
            }
        }
        let compressedTotal = try unzipTotalBytes(url)
        guard compressedTotal <= maxExtractedBytes else { throw PluginPackageError.tooLarge }

        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-package-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            let raw = staging.appendingPathComponent("raw", isDirectory: true)
            try unzip(url, to: raw)
            let (content, count, bytes) = try inspectExtractedTree(raw)
            let manifestURL = content.appendingPathComponent("plugin.json")
            guard manifestURL.exists else {
                throw PluginPackageError.missingManifest
            }
            guard let data = try? Data(contentsOf: manifestURL) else {
                throw PluginPackageError.missingManifest
            }
            let manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
            try manifest.validate()
            if let native = manifest.native {
                let dylib = content.appendingPathComponent(native.dylib).standardizedFileURL
                let root = content.standardizedFileURL.path
                guard dylib.path.hasPrefix(root + "/"),
                      FileManager.default.fileExists(atPath: dylib.path) else {
                    throw PluginPackageError.missingNative(native.dylib)
                }
            }
            return PreparedPluginPackage(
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

    static func cleanup(_ prepared: PreparedPluginPackage) {
        try? FileManager.default.removeItem(at: prepared.stagingRoot)
    }

    /// 把插件目录打成可分享的 zip 包；排除用户数据（values.json / output / 备份）。
    static func exportArchive(from pluginDirectory: URL, manifest: PluginManifest) throws -> Data {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("toolbox-export-\(UUID().uuidString)", isDirectory: true)
        let archive = staging.deletingLastPathComponent()
            .appendingPathComponent("toolbox-export-\(UUID().uuidString).zip")
        defer {
            try? FileManager.default.removeItem(at: staging)
            try? FileManager.default.removeItem(at: archive)
        }
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)

        let existingManifest = pluginDirectory.appendingPathComponent("plugin.json")
        if FileManager.default.fileExists(atPath: existingManifest.path) {
            try FileManager.default.copyItem(at: existingManifest, to: staging.appendingPathComponent("plugin.json"))
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(manifest).write(to: staging.appendingPathComponent("plugin.json"))
        }

        let children = (try? FileManager.default.contentsOfDirectory(
            at: pluginDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in children {
            let name = child.lastPathComponent
            if name == "plugin.json" || name == "values.json" || name == "output"
                || name.hasPrefix("plugin.json.bak-") {
                continue
            }
            try FileManager.default.copyItem(
                at: child,
                to: staging.appendingPathComponent(name)
            )
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.arguments = ["-qr", archive.path, "."]
        process.currentDirectoryURL = staging
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw PluginPackageError.unzipFailed(
                String(decoding: output, as: UTF8.self)
            )
        }
        return try Data(contentsOf: archive)
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    // MARK: 私有

    private static func inspectExtractedTree(_ raw: URL) throws -> (URL, Int, Int) {
        var content = raw
        if !raw.appendingPathComponent("plugin.json").exists {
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
        ) else { throw PluginPackageError.unzipFailed("无法遍历解压目录") }

        for case let fileURL as URL in enumerator {
            let values = try fileURL.resourceValues(forKeys: Set(keys))
            if values.isSymbolicLink == true {
                throw PluginPackageError.symlinkFound(fileURL.path)
            }
            if values.isDirectory == true { continue }
            guard values.isRegularFile == true else {
                throw PluginPackageError.unsafePath(fileURL.path)
            }
            fileCount += 1
            totalBytes += values.fileSize ?? 0
        }
        guard totalBytes <= maxExtractedBytes else { throw PluginPackageError.tooLarge }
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
        throw PluginPackageError.unzipFailed("无法读取解压大小")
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
            // unzip 遇到非 ASCII 文件名时可能输出非法 UTF-8；用 lossy 解码保留 ASCII 结构行
            let output = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                throw PluginPackageError.unzipFailed(output.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return output
        } catch let error as PluginPackageError {
            throw error
        } catch {
            throw PluginPackageError.unzipFailed(error.localizedDescription)
        }
    }
}

private extension URL {
    var exists: Bool { FileManager.default.fileExists(atPath: path) }
}
