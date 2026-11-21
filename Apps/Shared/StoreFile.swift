import Foundation

/// 数据文件解码失败时的保底处理：先把损坏文件挪到备份，再使用 seed/空数据。
/// 避免“静默清空 + 下一次保存覆盖原文件”造成不可逆丢失。
enum StoreFile {
    static let currentVersion = 1

    /// 带 schemaVersion 的 JSON 信封；旧版本文件是裸数组，读取时自动兼容。
    struct StoreEnvelope<Value: Codable>: Codable {
        var schemaVersion: Int
        var data: Value
    }

    static func load<Value: Codable>(_ type: Value.Type, from url: URL) -> Value? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(StoreEnvelope<Value>.self, from: raw) {
            guard envelope.schemaVersion <= currentVersion else {
                NSLog("StoreCodec: \(url.lastPathComponent) 版本 \(envelope.schemaVersion) 高于当前 \(currentVersion)")
                return nil
            }
            return envelope.data
        }
        // 旧格式：直接是裸数组/对象
        return try? decoder.decode(Value.self, from: raw)
    }

    static func save<Value: Codable>(_ value: Value, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(StoreEnvelope(schemaVersion: currentVersion, data: value))
        try data.write(to: url, options: .atomic)
    }

    static func recoverCorrupt(_ url: URL, label: String) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp).json")
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            NSLog("\(label) 解码失败，原文件已备份到 \(backup.path)")
        } catch {
            NSLog("\(label) 解码失败且备份失败: \(error)")
        }
    }
}
