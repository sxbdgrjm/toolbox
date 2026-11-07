import Combine
import Foundation

struct LauncherEntry: Identifiable, Codable, Hashable {
    let id: UUID
    var name: String
    var target: String

    init(id: UUID = UUID(), name: String, target: String) {
        self.id = id
        self.name = name
        self.target = target
    }
}

/// 快速启动项的本地持久化（JSON，原子写）。
final class LauncherStore: ObservableObject {
    @Published var entries: [LauncherEntry] = []

    private var fileURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.launcher", isDirectory: true)
        return dir.appendingPathComponent("data.json")
    }

    init() {
        load()
    }

    func load() {
        if let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode([LauncherEntry].self, from: data) {
            entries = decoded
        } else {
            entries = [
                LauncherEntry(name: "Google", target: "https://www.google.com"),
                LauncherEntry(name: "GitHub", target: "https://github.com"),
                LauncherEntry(name: "YouTube", target: "https://www.youtube.com"),
            ]
        }
    }

    func persist() {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(entries)
            try data.write(to: fileURL, options: .atomic)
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
