import Foundation

/// 数据文件解码失败时的保底处理：先把损坏文件挪到备份，再使用 seed/空数据。
/// 避免“静默清空 + 下一次保存覆盖原文件”造成不可逆丢失。
enum StoreFile {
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
