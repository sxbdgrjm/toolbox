import Foundation

/// 数据文件的读取、保存与损坏兜底。
///
/// `loadResult` 把 “文件不存在 / 正常数据 / 损坏 / 版本高于当前” 区分开：
/// 版本过新时只读拒绝并保留原文件，调用方不得把它当损坏文件改名或覆盖。
enum StoreFile {
    static let currentVersion = 1

    /// 带 schemaVersion 的 JSON 信封；旧版本文件是裸数组，读取时自动兼容。
    struct StoreEnvelope<Value: Codable>: Codable {
        var schemaVersion: Int
        var data: Value
    }

    private struct EnvelopeProbe: Decodable {
        let schemaVersion: Int
    }

    enum LoadResult<Value> {
        case missing
        case loaded(Value)
        /// 读取或解析失败；原文件仍在原处。
        case corrupt(String)
        /// schemaVersion 高于当前版本：只读拒绝，禁止改名/Save 覆盖。
        case unsupportedVersion(Int)
    }

    enum StoreFileError: LocalizedError {
        case backupFailed(source: String, destination: String, reason: String)

        var errorDescription: String? {
            switch self {
            case .backupFailed(let source, let destination, let reason):
                return L10n.format("%@ 解码失败，备份到 %@ 也失败（%@）；为避免覆盖原文件，已停止加载", source, destination, reason)
            }
        }
    }

    static func loadResult<Value: Codable>(_ type: Value.Type, from url: URL) -> LoadResult<Value> {
        let trace = AppLog.trace(.fileRead)
        defer { trace?.finish() }
        guard FileManager.default.fileExists(atPath: url.path) else { trace?.missing = true; return .missing }
        let raw: Data
        do {
            raw = try Data(contentsOf: url)
        } catch {
            return .corrupt(L10n.format("读取失败：%@", error.localizedDescription))
        }
        let decoder = JSONDecoder()
        if let probe = try? decoder.decode(EnvelopeProbe.self, from: raw) {
            // 先只看 schemaVersion：更高版本的数据结构可能已变化，不能因为 data 解码失败就当成损坏。
            if probe.schemaVersion > currentVersion {
                NSLog("StoreFile: 版本 \(probe.schemaVersion) 高于当前 \(currentVersion)，保留原文件")
                return .unsupportedVersion(probe.schemaVersion)
            }
            if let envelope = try? decoder.decode(StoreEnvelope<Value>.self, from: raw) {
                trace?.success = true
                return .loaded(envelope.data)
            }
            if let value = try? decoder.decode(Value.self, from: raw) {
                trace?.success = true
                return .loaded(value)
            }
            return .corrupt("JSON 无法解析")
        }
        // 旧格式：直接是裸数组/对象
        if let value = try? decoder.decode(Value.self, from: raw) {
            trace?.success = true
            return .loaded(value)
        }
        return .corrupt("JSON 无法解析")
    }

    /// 兼容旧调用：仅在读到可用数据时返回；需要区分 “损坏 / 版本过高” 的调用方请用 `loadResult`。
    static func load<Value: Codable>(_ type: Value.Type, from url: URL) -> Value? {
        guard case .loaded(let value) = loadResult(type, from: url) else { return nil }
        return value
    }

    static func save<Value: Codable>(_ value: Value, to url: URL) throws {
        let trace = AppLog.trace(.fileWrite)
        defer { trace?.finish() }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(StoreEnvelope(schemaVersion: currentVersion, data: value))
        try data.write(to: url, options: .atomic)
        trace?.success = true
    }

    /// 把损坏文件挪到备份并返回备份 URL；没有文件时返回 nil。
    /// 移动失败会抛错：调用方必须保留错误状态，不得进入会自动覆盖原文件的种子数据流程。
    @discardableResult
    static func recoverCorrupt(_ url: URL, label: String) throws -> URL? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: url.path) else { return nil }
        let directory = url.deletingLastPathComponent()
        // 纳秒级时间戳 + 随机后缀：同一秒内重复恢复也不会撞名覆盖备份。
        let stamp = UInt64(Date().timeIntervalSince1970 * 1_000_000)
        let token = UUID().uuidString.prefix(8)
        var backup = directory.appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)-\(token).json")
        var attempt = 1
        while fileManager.fileExists(atPath: backup.path), attempt < 100 {
            backup = directory.appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)-\(token)-\(attempt).json")
            attempt += 1
        }
        do {
            try fileManager.moveItem(at: url, to: backup)
            NSLog("StoreFile: 解码失败，原文件已备份")
            return backup
        } catch {
            NSLog("StoreFile: 解码失败且备份失败: code=\((error as NSError).code)")
            throw StoreFileError.backupFailed(
                source: url.path,
                destination: backup.path,
                reason: error.localizedDescription
            )
        }
    }
}
