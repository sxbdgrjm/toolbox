import Combine
import Foundation

// MARK: - 模板

/// 一条文本模板。
struct TextTemplate: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var content: String
    var isDynamic = false
    var createdAt: Date
    /// 最近使用时间：用于列表排序（旧数据为 nil）。
    var lastUsedAt: Date?
    /// 分组名；nil 表示未分组（旧 JSON 没有该字段，读取时按 nil 处理）。
    var group: String?

    /// 无分组模板在列表里的分区名。
    static let ungroupedTitle = "未分组"

    init(
        id: UUID = UUID(),
        title: String,
        content: String,
        createdAt: Date = Date(),
        lastUsedAt: Date? = nil,
        group: String? = nil
    ) {
        self.id = id
        self.title = title
        self.content = content
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
        self.group = group
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case content
        case isDynamic
        case createdAt
        case lastUsedAt
        case group
    }

    /// 兼容旧 JSON：group 缺省为 nil；其余字段与旧版一致。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        content = try container.decode(String.self, forKey: .content)
        isDynamic = try container.decodeIfPresent(Bool.self, forKey: .isDynamic) ?? false
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        lastUsedAt = try container.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        group = try container.decodeIfPresent(String.self, forKey: .group)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(content, forKey: .content)
        if isDynamic { try container.encode(true, forKey: .isDynamic) }
        try container.encode(createdAt, forKey: .createdAt)
        try container.encodeIfPresent(lastUsedAt, forKey: .lastUsedAt)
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

    static let seeds: [TextTemplate] = [
        TextTemplate(
            title: L10n.t("Git 提交模板"),
            content: L10n.t("feat(scope): 简述改动\n\n- 变更点 1\n- 变更点 2"),
            group: L10n.t("开发")
        ),
        TextTemplate(
            title: L10n.t("常用 Shell"),
            content: "git status && git log --oneline -5",
            group: L10n.t("日常")
        ),
    ]
}

/// 文本模板的本地持久化（JSON，原子写）。
final class PasteStore: ObservableObject {
    @Published var templates: [TextTemplate] = []
    /// R3-15 / P3-03：数据文件异常或版本过高时的可见提示（不再静默回退种子数据）。
    @Published private(set) var loadWarning: String?

    /// 运行中的共享实例（未指定 fileURL 的正式实例）；导出快照 / 导入后同步使用（C01-05）。
    static weak var current: PasteStore?

    /// 未指定 fileURL 时使用的数据文件位置（导出/导入与自检共用）。
    static var dataFileURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.paste", isDirectory: true)
        return dir.appendingPathComponent("data.json")
    }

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
        // PanelController 在启动时创建本 store：借这个最早的生命周期钩子，
        // 启动「设置页 ↔ Agent」的数据导出/导入命令监听（见 ExportService.swift）。
        if fileURL == nil {
            ToolboxDataTransfer.activate()
        }
    }

    deinit {
        if let importObserver {
            NotificationCenter.default.removeObserver(importObserver)
        }
    }

    /// 最近使用的排在前面；都没用过时按创建时间倒序。
    var sortedTemplates: [TextTemplate] {
        templates.sorted { lhs, rhs in
            let left = lhs.lastUsedAt ?? Date.distantPast
            let right = rhs.lastUsedAt ?? Date.distantPast
            if left != right { return left > right }
            return lhs.createdAt > rhs.createdAt
        }
    }

    /// 按分组聚合后的列表顺序：命名的分组按名称排序，「未分组」放最后。
    var groupedTemplates: [(title: String, templates: [TextTemplate])] {
        let groups = Dictionary(grouping: sortedTemplates) { $0.groupTitle }
        let named = groups.keys
            .filter { $0 != TextTemplate.ungroupedTitle }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let ordered = named + (groups[TextTemplate.ungroupedTitle] == nil ? [] : [TextTemplate.ungroupedTitle])
        return ordered.compactMap { title in
            guard let items = groups[title] else { return nil }
            return (title: title, templates: items)
        }
    }

    /// 已有分组名（去重排序），供编辑器快捷选择。
    var existingGroups: [String] {
        Set(templates.compactMap { TextTemplate.normalizedGroup($0.group) })
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func touch(id: UUID) {
        guard !isReadOnly else { return }
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        templates[index].lastUsedAt = Date()
        persist()
    }

    /// R3-15：区分“文件损坏（已备份）”与“版本过高（只读拒绝）”，并把结果暴露到界面。
    /// 备份失败或版本过高时保留原文件并禁止 persist，避免静默清空后下一次保存覆盖原数据。
    func load() {
        switch StoreFile.loadResult([TextTemplate].self, from: fileURL) {
        case .missing:
            templates = TextTemplate.seeds
            loadWarning = nil
            isReadOnly = false
        case .loaded(let loaded):
            templates = loaded
            loadWarning = nil
            isReadOnly = false
            persist() // 旧格式顺手升级
        case .unsupportedVersion(let version):
            // P3-03：未来版本的数据只读拒绝，不改名、不覆盖、不写盘。
            templates = []
            isReadOnly = true
            loadWarning = L10n.format("模板数据由更高版本（schema %@）写入，当前版本无法读取；原文件未改动，请升级工具箱后再试。", String(version))
        case .corrupt:
            do {
                let backup = try StoreFile.recoverCorrupt(fileURL, label: "PasteStore")
                templates = TextTemplate.seeds
                isReadOnly = false
                if let backup {
                    loadWarning = L10n.format("模板数据文件异常，已备份为 %@ 并回退为默认模板；原数据可从该备份手动恢复。", backup.lastPathComponent)
                } else {
                    loadWarning = L10n.t("模板数据文件异常，已回退为默认模板；未找到可恢复的原文件。")
                }
            } catch {
                // 备份失败：保留原文件，不清空、不写盘，避免下一次保存覆盖。
                templates = []
                isReadOnly = true
                loadWarning = L10n.t("模板数据文件异常且备份失败，已保留原文件未覆盖；请先手动备份数据文件后再重试。")
            }
        }
    }

    /// 用户确认提示后收起提示；不改动数据文件。
    func dismissLoadWarning() {
        // C26-12：只读状态（未来 schema / 备份失败）下告警不可关闭，避免用户误以为可以继续编辑。
        guard !isReadOnly else { return }
        loadWarning = nil
    }

    func persist() {
        guard !isReadOnly else {
            NSLog("PasteStore: persist skipped, data file is read-only (newer schema or failed backup)")
            return
        }
        do {
            try StoreFile.save(templates, to: fileURL)
        } catch {
            NSLog("PasteStore persist failed: code=\((error as NSError).code)")
        }
    }

    /// R3-13：内容为空时不入库并返回 nil；返回非 nil 即代表已入库。
    @discardableResult
    func add(title: String, content: String, group: String? = nil, dynamic: Bool = false) -> TextTemplate? {
        guard !isReadOnly else { return nil }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var template = TextTemplate(
            title: name.isEmpty ? String(trimmed.prefix(16)) : name,
            content: trimmed,
            group: TextTemplate.normalizedGroup(group)
        )
        template.isDynamic = dynamic
        templates.insert(template, at: 0)
        persist()
        return template
    }

    /// R3-13：返回是否真的找到并更新了目标模板。
    @discardableResult
    func update(id: UUID, title: String, content: String, group: String? = nil, dynamic: Bool = false) -> Bool {
        guard !isReadOnly else { return false }
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return false }
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        templates[index].title = name.isEmpty ? String(trimmed.prefix(16)) : name
        templates[index].content = trimmed
        templates[index].isDynamic = dynamic
        templates[index].group = TextTemplate.normalizedGroup(group)
        persist()
        return true
    }

    /// R3-13：返回是否真的删除了目标模板。
    @discardableResult
    func delete(id: UUID) -> Bool {
        guard !isReadOnly else { return false }
        guard templates.contains(where: { $0.id == id }) else { return false }
        templates.removeAll { $0.id == id }
        persist()
        return true
    }

    /// 数据导入：整体替换模板文件。运行中的 store 通过通知自行 reload。
    static func writeImportedTemplates(_ imported: [TextTemplate]) throws {
        try StoreFile.save(imported, to: dataFileURL)
    }
}

/// 只解析模板原文一次。剪贴板和填空值均视作字面文本，避免级联替换。
struct TemplatePlan {
    let template: TextTemplate
    private var tokens: [(Range<String.Index>, String)] = []
    private(set) var fields: [String] = []
    private(set) var needsClipboard = false
    private static let pattern = try! NSRegularExpression(pattern: #"\{\{(date|time|clipboard|input:[^{}\r\n]{1,64})\}\}"#)

    init?(_ template: TextTemplate) {
        self.template = template
        let source = template.content
        guard source.utf8.count <= 1_048_576 else { return nil }
        guard template.isDynamic else { return }
        var matches = [NSTextCheckingResult]()
        Self.pattern.enumerateMatches(in: source, range: NSRange(source.startIndex..., in: source)) { match, _, stop in
            if let match { matches.append(match) }
            if matches.count > 256 { stop.pointee = true }
        }
        guard matches.count <= 256 else { return nil }
        for match in matches {
            guard let range = Range(match.range, in: source),
                  let body = Range(match.range(at: 1), in: source) else { continue }
            let key = String(source[body])
            if key == "clipboard" { needsClipboard = true }
            if key.hasPrefix("input:") {
                let name = String(key.dropFirst(6))
                if !fields.contains(name) { fields.append(name) }
            }
            tokens.append((range, key))
        }
    }

    func render(values: [String: String], clipboard: String?, now: Date = Date()) -> String? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let date = formatter.string(from: now)
        formatter.dateFormat = "HH:mm"
        let time = formatter.string(from: now)
        let source = template.content
        var cursor = source.startIndex
        var output = ""
        for (range, key) in tokens {
            output += source[cursor..<range.lowerBound]
            let value: String?
            switch key {
            case "date": value = date
            case "time": value = time
            case "clipboard": value = clipboard
            default: value = values[String(key.dropFirst(6))]
            }
            guard let value, !value.isEmpty, value.utf8.count <= 1_048_576 - output.utf8.count else { return nil }
            output += value
            cursor = range.upperBound
        }
        output += source[cursor...]
        return output.utf8.count <= 1_048_576 ? output : nil
    }
}
