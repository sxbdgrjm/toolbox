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
    /// R3-15 / P3-03：数据文件异常或版本过高时的可见提示（不再静默回退种子数据）。
    @Published private(set) var loadWarning: String?

    /// 运行中的共享实例（未指定 fileURL 的正式实例）；导出快照 / 导入后同步使用（C01-05）。
    static weak var current: LauncherStore?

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
    /// 原文件因版本过高或备份失败而必须保留时置 true，禁止后续 persist 覆盖它。
    @Published private(set) var isReadOnly = false

    private var fileURL: URL {
        fileURLOverride ?? Self.dataFileURL
    }

    init(fileURL: URL? = nil) {
        fileURLOverride = fileURL
        if fileURL == nil {
            Self.current = self
        }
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
        guard !isReadOnly else { return }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].lastUsedAt = Date()
        persist()
    }

    func load() {
        switch StoreFile.loadResult([LauncherEntry].self, from: fileURL) {
        case .missing:
            entries = Self.seeds
            loadWarning = nil
            isReadOnly = false
        case .loaded(let loaded):
            entries = loaded
            loadWarning = nil
            isReadOnly = false
            persist() // 旧格式顺手升级
        case .unsupportedVersion(let version):
            // P3-03：未来版本的数据只读拒绝，不改名、不覆盖、不写盘。
            entries = []
            isReadOnly = true
            loadWarning = L10n.format("快捷方式数据由更高版本（schema %@）写入，当前版本无法读取；原文件未改动，请升级工具箱后再试。", String(version))
        case .corrupt:
            do {
                let backup = try StoreFile.recoverCorrupt(fileURL, label: "LauncherStore")
                entries = Self.seeds
                isReadOnly = false
                if let backup {
                    loadWarning = L10n.format("快捷方式数据文件异常，已备份为 %@ 并回退为默认站点；原数据可从该备份手动恢复。", backup.lastPathComponent)
                } else {
                    loadWarning = L10n.t("快捷方式数据文件异常，已回退为默认站点；未找到可恢复的原文件。")
                }
            } catch {
                // 备份失败：保留原文件，不清空、不写盘，避免下一次保存覆盖。
                entries = []
                isReadOnly = true
                loadWarning = L10n.t("快捷方式数据文件异常且备份失败，已保留原文件未覆盖；请先手动备份数据文件后再重试。")
            }
        }
    }

    /// 用户确认提示后收起提示；不改动数据文件。
    func dismissLoadWarning() {
        guard !isReadOnly else { return }
        loadWarning = nil
    }

    func persist() {
        guard !isReadOnly else {
            NSLog("LauncherStore: persist skipped, data file is read-only (newer schema or failed backup)")
            return
        }
        do {
            try StoreFile.save(entries, to: fileURL)
        } catch {
            NSLog("LauncherStore persist failed: code=\((error as NSError).code)")
        }
    }

    @discardableResult
    func add(name: String, target: String, group: String? = nil) -> LauncherEntry? {
        guard !isReadOnly else { return nil }
        let entry = LauncherEntry(
            name: name,
            target: target,
            group: LauncherEntry.normalizedGroup(group)
        )
        entries.insert(entry, at: 0)
        persist()
        return entry
    }

    /// 编辑已有项：返回是否真的找到并更新了目标项（R3-13 同类静默失败修正）。
    @discardableResult
    func update(id: UUID, name: String, target: String, group: String? = nil) -> Bool {
        guard !isReadOnly else { return false }
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return false }
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedTarget = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else { return false }
        entries[index].name = trimmedName.isEmpty ? trimmedTarget : trimmedName
        entries[index].target = trimmedTarget
        entries[index].group = LauncherEntry.normalizedGroup(group)
        persist()
        return true
    }

    /// 返回是否真的删除了目标项。
    @discardableResult
    func delete(id: UUID) -> Bool {
        guard !isReadOnly else { return false }
        guard entries.contains(where: { $0.id == id }) else { return false }
        entries.removeAll { $0.id == id }
        persist()
        return true
    }

    /// 数据导入：整体替换启动项文件。运行中的 store 通过通知自行 reload。
    static func writeImportedEntries(_ imported: [LauncherEntry]) throws {
        try StoreFile.save(imported, to: dataFileURL)
    }
}
