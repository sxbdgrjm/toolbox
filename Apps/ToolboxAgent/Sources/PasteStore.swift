import Combine
import Foundation

/// 一条文本模板。
struct TextTemplate: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var content: String
    var createdAt: Date
    /// 最近使用时间：用于列表排序（旧数据为 nil）。
    var lastUsedAt: Date?

    init(id: UUID = UUID(), title: String, content: String, createdAt: Date = Date(), lastUsedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.content = content
        self.createdAt = createdAt
        self.lastUsedAt = lastUsedAt
    }

    static let seeds: [TextTemplate] = [
        TextTemplate(
            title: "Git 提交模板",
            content: "feat(scope): 简述改动\n\n- 变更点 1\n- 变更点 2"
        ),
        TextTemplate(
            title: "常用 Shell",
            content: "git status && git log --oneline -5"
        ),
    ]
}

/// 文本模板的本地持久化（JSON，原子写）。
final class PasteStore: ObservableObject {
    @Published var templates: [TextTemplate] = []

    private var fileURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.paste", isDirectory: true)
        return dir.appendingPathComponent("data.json")
    }

    init() {
        load()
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

    func touch(id: UUID) {
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        templates[index].lastUsedAt = Date()
        persist()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else {
            templates = TextTemplate.seeds
            return
        }
        do {
            templates = try JSONDecoder().decode([TextTemplate].self, from: data)
        } catch {
            StoreFile.recoverCorrupt(fileURL, label: "PasteStore")
            templates = TextTemplate.seeds
        }
    }

    func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(templates)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("PasteStore persist failed: \(error)")
        }
    }

    @discardableResult
    func add(title: String, content: String) -> TextTemplate {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return TextTemplate(title: title, content: content) }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = TextTemplate(
            title: name.isEmpty ? String(trimmed.prefix(16)) : name,
            content: trimmed
        )
        templates.insert(template, at: 0)
        persist()
        return template
    }

    func update(id: UUID, title: String, content: String) {
        guard let index = templates.firstIndex(where: { $0.id == id }) else { return }
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        templates[index].title = name.isEmpty ? String(content.prefix(16)) : name
        templates[index].content = content.trimmingCharacters(in: .whitespacesAndNewlines)
        persist()
    }

    func delete(id: UUID) {
        templates.removeAll { $0.id == id }
        persist()
    }
}
