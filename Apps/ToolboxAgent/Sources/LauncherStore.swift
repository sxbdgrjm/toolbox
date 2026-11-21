import Combine
import Foundation

/// 一条快速启动项。
struct LauncherEntry: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    /// 网址或文件/文件夹路径（保持字符串，不做 bookmark）。
    var target: String
    /// 最近打开时间：用于列表排序（旧数据为 nil）。
    var lastUsedAt: Date?
    /// 创建时间：新增项默认排前面（旧数据为 nil）。
    var createdAt: Date?
    /// 分组名；nil 表示未分组（旧 JSON 没有该字段，读取时按 nil 处理）。
    var group: String?

    /// 无分组启动项在列表里的分区名。
    static let ungroupedTitle = "未分组"

    init(
        id: UUID = UUID(),
        name: String,
        target: String,
        lastUsedAt: Date? = nil,
        createdAt: Date? = Date(),
        group: String? = nil
    ) {
        self.id = id
        self.name = name
        self.target = target
        self.lastUsedAt = lastUsedAt
        self.createdAt = createdAt
        self.group = group
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case target
        case lastUsedAt
        case createdAt
        case group
    }

    /// 兼容旧 JSON：group 缺省为 nil；其余字段与旧版一致。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        target = try container.decode(String.self, forKey: .target)
        lastUsedAt = try container.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
        group = try container.decodeIfPresent(String.self, forKey: .group)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(target, forKey: .target)
        try container.encodeIfPresent(lastUsedAt, forKey: .lastUsedAt)
        try container.encodeIfPresent(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(group, forKey: .group)
    }

    /// 列表展示用：空分组名归一到 nil。
    static func normalizedGroup(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var groupTitle: String {
        Self.normalizedGroup(group) ?? Self.ungroupedTitle
    }
}

/// 快速启动项的本地持久化（JSON，原子写）。
final class LauncherStore: ObservableObject {
    @Published var entries: [LauncherEntry] = []

    /// 未指定 fileURL 时使用的数据文件位置（导出/导入与自检共用）。
    static var dataFileURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.launcher", isDirectory: true)
        return dir.appendingPathComponent("data.json")
    }

    static let seeds: [LauncherEntry] = [
        LauncherEntry(name: "Google", target: "https://www.google.com"),
        LauncherEntry(name: "GitHub", target: "https://github.com"),
        LauncherEntry(name: "YouTube", target: "https://www.youtube.com"),
    ]

    private let fileURLOverride: URL?
    /// 数据导入完成后重新读取磁盘，避免运行中的面板继续持有旧数组。
    private var importObserver: NSObjectProtocol?

    private var fileURL: URL {
        fileURLOverride ?? Self.dataFileURL
    }

    init(fileURL: URL? = nil) {
        fileURLOverride = fileURL
        load()
        importObserver = NotificationCenter.default.addObserver(
            forName: ToolboxDataTransfer.importAppliedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.load()
        }
    }

    deinit {
        if let importObserver {
            NotificationCenter.default.removeObserver(importObserver)
        }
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

    /// 按分组聚合后的列表顺序：命名的分组按名称排序，「未分组」放最后。
    var groupedEntries: [(title: String, entries: [LauncherEntry])] {
        let groups = Dictionary(grouping: sortedEntries) { $0.groupTitle }
        let named = groups.keys
            .filter { $0 != LauncherEntry.ungroupedTitle }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let ordered = named + (groups[LauncherEntry.ungroupedTitle] == nil ? [] : [LauncherEntry.ungroupedTitle])
        return ordered.compactMap { title in
            guard let items = groups[title] else { return nil }
            return (title: title, entries: items)
        }
    }

    /// 已有分组名（去重排序），供编辑器快捷选择。
    var existingGroups: [String] {
        Set(entries.compactMap { LauncherEntry.normalizedGroup($0.group) })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
    func add(name: String, target: String, group: String? = nil) -> LauncherEntry {
        let entry = LauncherEntry(
            name: name,
            target: target,
            group: LauncherEntry.normalizedGroup(group)
        )
        entries.insert(entry, at: 0)
        persist()
        return entry
    }

    /// 编辑已有项：名称 / 目标 / 分组都可改（目标仍是字符串）。
    func update(id: UUID, name: String, target: String, group: String? = nil) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        entries[index].name = trimmedName.isEmpty ? trimmedTarget : trimmedName
        entries[index].target = trimmedTarget
        entries[index].group = LauncherEntry.normalizedGroup(group)
        persist()
    }

    func delete(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    /// 数据导入：整体替换启动项文件。运行中的 store 通过通知自行 reload。
    static func writeImportedEntries(_ imported: [LauncherEntry]) throws {
        try StoreFile.save(imported, to: dataFileURL)
    }
}
