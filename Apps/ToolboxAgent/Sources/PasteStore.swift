import Combine
import Foundation

// MARK: - 模板变量

struct TemplateVariable: Identifiable, Hashable {
    let name: String
    let summary: String
    let example: String

    var token: String { "{{\(name)}}" }
    var id: String { name }
}

/// 文本模板支持的占位变量：粘贴前展开，未知变量原样保留。
enum TemplateVariables {
    static let all: [TemplateVariable] = [
        .init(name: "date", summary: "日期（yyyy-MM-dd）", example: "2026-11-22"),
        .init(name: "time", summary: "时间（HH:mm）", example: "15:30"),
        .init(name: "datetime", summary: "日期 + 时间", example: "2026-11-22 15:30"),
        .init(name: "clipboard", summary: "当前剪贴板文本", example: "从别处复制的内容"),
        .init(name: "uuid", summary: "新唯一编号", example: "A1B2C3D4-…"),
    ]

    /// 支持的变量名（不含大括号）。
    static var names: [String] { all.map(\.name) }

    /// 编辑器提示文案（悬停说明）。
    static let hint = "粘贴前展开：{{date}} 日期、{{time}} 时间、{{datetime}} 日期+时间、{{clipboard}} 当前剪贴板、{{uuid}} 唯一编号。例：\"{{date}} 提交日报：{{clipboard}}\"；未知变量原样保留。"

    /// 展开模板：{{date}} yyyy-MM-dd、{{time}} HH:mm、{{datetime}} yyyy-MM-dd HH:mm、
    /// {{clipboard}} 当前剪贴板文本、{{uuid}} 新 UUID；无法识别的变量保持原样。
    static func expand(
        _ source: String,
        now: Date = Date(),
        clipboard: String = "",
        uuid: UUID = UUID()
    ) -> String {
        guard source.contains("{{"), source.contains("}}") else { return source }

        var output = ""
        output.reserveCapacity(source.count)
        var cursor = source.startIndex

        while cursor < source.endIndex {
            guard let open = source[cursor...].range(of: "{{") else {
                output.append(contentsOf: source[cursor...])
                break
            }
            output.append(contentsOf: source[cursor..<open.lowerBound])

            guard let close = source[open.upperBound...].range(of: "}}") else {
                // 没闭合的 {{ 原样保留
                output.append(contentsOf: source[open.lowerBound...])
                break
            }

            let rawName = source[open.upperBound..<close.lowerBound]
            let name = rawName.trimmingCharacters(in: .whitespaces)
            if let value = replacement(for: name, now: now, clipboard: clipboard, uuid: uuid) {
                output.append(value)
            } else {
                // 未知变量：连内部空格一起原样输出
                output.append(contentsOf: source[open.lowerBound..<close.upperBound])
            }
            cursor = close.upperBound
        }
        return output
    }

    private static func replacement(
        for name: String,
        now: Date,
        clipboard: String,
        uuid: UUID
    ) -> String? {
        switch name {
        case "date":
            return formatter("yyyy-MM-dd").string(from: now)
        case "time":
            return formatter("HH:mm").string(from: now)
        case "datetime":
            return formatter("yyyy-MM-dd HH:mm").string(from: now)
        case "clipboard":
            return clipboard
        case "uuid":
            return uuid.uuidString
        default:
            return nil
        }
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = format
        return formatter
    }
}

// MARK: - 模板

/// 一条文本模板。
struct TextTemplate: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var content: String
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
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        lastUsedAt = try container.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        group = try container.decodeIfPresent(String.self, forKey: .group)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(content, forKey: .content)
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
            title: "Git 提交模板",
            content: "feat(scope): 简述改动\n\n- 变更点 1\n- 变更点 2",
            group: "开发"
        ),
        TextTemplate(
            title: "常用 Shell",
            content: "git status && git log --oneline -5",
            group: "日常"
        ),
    ]
}

/// 文本模板的本地持久化（JSON，原子写）。
final class PasteStore: ObservableObject {
    @Published var templates: [TextTemplate] = []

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
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        templates[index].lastUsedAt = Date()
        persist()
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            templates = TextTemplate.seeds
            return
        }
        if let loaded = StoreFile.load([TextTemplate].self, from: fileURL) {
            templates = loaded
            persist() // 旧格式顺手升级
        } else {
            StoreFile.recoverCorrupt(fileURL, label: "PasteStore")
            templates = TextTemplate.seeds
        }
    }

    func persist() {
        do {
            try StoreFile.save(templates, to: fileURL)
        } catch {
            NSLog("PasteStore persist failed: \(error)")
        }
    }

    @discardableResult
    func add(title: String, content: String, group: String? = nil) -> TextTemplate {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return TextTemplate(title: title, content: content) }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = TextTemplate(
            title: name.isEmpty ? String(trimmed.prefix(16)) : name,
            content: trimmed,
            group: TextTemplate.normalizedGroup(group)
        )
        templates.insert(template, at: 0)
        persist()
        return template
    }

    func update(id: UUID, title: String, content: String, group: String? = nil) {
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        templates[index].title = name.isEmpty ? String(content.prefix(16)) : name
        templates[index].content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        templates[index].group = TextTemplate.normalizedGroup(group)
        persist()
    }

    func delete(id: UUID) {
        templates.removeAll { $0.id == id }
        persist()
    }

    /// 数据导入：整体替换模板文件。运行中的 store 通过通知自行 reload。
    static func writeImportedTemplates(_ imported: [TextTemplate]) throws {
        try StoreFile.save(imported, to: dataFileURL)
    }
}
