import Combine
import Foundation

struct LauncherEntry: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var target: String
    /// 最近打开时间：用于列表排序（旧数据为 nil）。
    var lastUsedAt: Date?
    /// 创建时间：新增项默认排前面（旧数据为 nil）。
    var createdAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        target: String,
        lastUsedAt: Date? = nil,
        createdAt: Date? = Date()
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.lastUsedAt = lastUsedAt
        self.createdAt = createdAt
    }
}

/// 快速启动项的本地持久化（JSON，原子写）。
final class LauncherStore: ObservableObject {
    @Published var entries: [LauncherEntry] = []

    static let seeds: [LauncherEntry] = [
        LauncherEntry(name: "Google", target: "https://www.google.com"),
        LauncherEntry(name: "GitHub", target: "https://github.com"),
        LauncherEntry(name: "YouTube", target: "https://www.youtube.com"),
    ]

    private let fileURLOverride: URL?

    private var fileURL: URL {
        if let fileURLOverride {
            return fileURLOverride
        }
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.launcher", isDirectory: true)
        return dir.appendingPathComponent("data.json")
    }

    init(fileURL: URL? = nil) {
        fileURLOverride = fileURL
        load()
    }

    /// 最近打开的排在前面。
    var sortedEntries: [LauncherEntry] {
        entries.sorted { lhs, rhs in
            let left = lhs.lastUsedAt ?? Date.distantPast
            let right = rhs.lastUsedAt ?? Date.distantPast
            if left != right { return left > right }
            let leftCreated = lhs.createdAt ?? Date.distantPast
            let rightCreated = rhs.createdAt ?? Date.distantPast
            if leftCreated != rightCreated { return leftCreated > rightCreated }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    func touch(id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].lastUsedAt = Date()
        persist()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            entries = Self.seeds
            return
        }
        if let loaded = StoreFile.load([LauncherEntry].self, from: fileURL) {
            entries = loaded
            persist() // 旧格式顺手升级
        } else {
            StoreFile.recoverCorrupt(fileURL, label: "LauncherStore")
            entries = Self.seeds
        }
    }

    func persist() {
        do {
            try StoreFile.save(entries, to: fileURL)
        } catch {
            NSLog("LauncherStore persist failed: \(error)")
        }
    }

    @discardableResult
    func add(name: String, target: String) -> LauncherEntry {
        let entry = LauncherEntry(name: name, target: target)
        entries.insert(entry, at: 0)
        persist()
        return entry
    }

    func delete(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }
}
