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
        case .unsafePath(let path): return L10n.format("插件包含不安全路径：%@", path)
        case .missingManifest: return "插件包根目录缺少 plugin.json"
        case .missingNative(let path): return L10n.format("插件包缺少原生 dylib：%@", path)
        case .unzipFailed(let message): return L10n.format("解压失败：%@", L10n.t(message))
        case .symlinkFound(let path): return L10n.format("插件包包含符号链接：%@", path)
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
        // 解压前按 `unzip -l` 的条目 Length 累加校验解压后体积，避免先写满磁盘再报错。
        let extractedTotal = try extractedTotalBytes(of: url)
        guard extractedTotal <= maxExtractedBytes else { throw PluginPackageError.tooLarge }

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

    /// 把插件目录打成可分享的 zip 包；默认排除用户数据（values.json / values-*.json / output / 备份）。
    /// `includeUserData: true` 时才显式带上本机用户数据（调用方需提示风险）。
    static func exportArchive(
        from pluginDirectory: URL,
        manifest: PluginManifest,
        includeUserData: Bool = false
    ) throws -> Data {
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
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        // C27-04：不对整个插件目录拒绝符号链接（output/ 等不导出的用户数据里允许有链接）；
        // 只对真正复制进 staging 的条目做检查（下面 rejectSymlinks(in: staging)）。
        for child in children {
            let name = child.lastPathComponent
            guard shouldExportEntry(name, includeUserData: includeUserData) else { continue }
            try FileManager.default.copyItem(
                at: child,
                to: staging.appendingPathComponent(name)
            )
        }
        try rejectSymlinks(in: staging)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        // -y：即使有漏网链接也只存链接本身，不跟随目标（纵深防御）。
        process.arguments = ["-qry", archive.path, "."]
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

    /// 递归拒绝任何符号链接（包括隐藏目录内的链接）；不跟随链接目标。
    private static func rejectSymlinks(in directory: URL) throws {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else { return }
        for case let url as URL in enumerator {
            if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                throw PluginPackageError.symlinkFound(url.path)
            }
        }
    }

    /// 导出前可列出的「将被打包的文件」清单（相对插件目录）；默认不含任何本机用户数据。
    static func exportFileList(
        from pluginDirectory: URL,
        manifest: PluginManifest,
        includeUserData: Bool = false
    ) -> [String] {
        let fm = FileManager.default
        var files: [String] = ["plugin.json"]
        let children = (try? fm.contentsOfDirectory(
            at: pluginDirectory,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        for child in children {
            let name = child.lastPathComponent
            guard shouldExportEntry(name, includeUserData: includeUserData) else { continue }
            if (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { continue }
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: child.path, isDirectory: &isDirectory), isDirectory.boolValue {
                guard let enumerator = fm.enumerator(
                    at: child,
                    includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                for case let url as URL in enumerator {
                    if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { continue }
                    let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
                    guard isFile else { continue }
                    let relative = String(url.path.dropFirst(child.path.count + 1))
                    files.append(name + "/" + relative)
                }
            } else {
                files.append(name)
            }
        }
        return files.sorted()
    }

    /// 模块页面数据文件名：`values-<module-id>.json`（module id 只允许小写字母/数字/-/_）。
    static func isModuleValuesFileName(_ name: String) -> Bool {
        guard name.hasPrefix("values-"), name.hasSuffix(".json") else { return false }
        let moduleID = String(name.dropFirst("values-".count).dropLast(".json".count))
        return !moduleID.isEmpty
            && moduleID.range(of: #"^[a-z0-9_-]+$"#, options: .regularExpression) != nil
    }

    /// 本机用户数据：主页面 / 模块页面字段值与 output 目录。
    static func isUserDataEntry(_ name: String) -> Bool {
        name == "values.json" || name == "output" || isModuleValuesFileName(name)
    }

    private static func shouldExportEntry(_ name: String, includeUserData: Bool) -> Bool {
        if name == "plugin.json" || name.hasPrefix("plugin.json.bak-") { return false }
        if !includeUserData, isUserDataEntry(name) { return false }
        return true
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

    /// 解压后总字节数：逐条累加 `unzip -l` 的 Length 列（不要取末行的文件数）。
    /// 兜底才读末行第一个字段，因为末行格式是 `<解压总字节>  <文件数> files`。
    static func extractedTotalBytes(of url: URL) throws -> Int {
        let output = try runUnzip(["-l", url.path])
        var sum: Int64 = 0
        var parsedEntries = 0
        for line in output.split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 4, let length = Int64(parts[0]), length >= 0 else { continue }
            if sum > Int64.max - length { return Int.max }
            sum += length
            parsedEntries += 1
        }
        if parsedEntries > 0 { return Int(sum) }
        for line in output.split(separator: "\n").reversed() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            if parts.count >= 3, parts.last == "files" || parts.last == "file",
               let total = Int(parts[0]) {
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
