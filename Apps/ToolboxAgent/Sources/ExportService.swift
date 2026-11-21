import AppKit
import Foundation

// MARK: - 导出文件格式

/// 备份文件 schema 版本。导入时只接受 <= 当前版本的备份。
struct ToolboxExport: Codable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var exportedAt: Date
    var generator: String
    var templates: [TextTemplate]
    var launchers: [LauncherEntry]
    var alarms: [Alarm]
    var conversations: [Conversation]

    init(
        templates: [TextTemplate],
        launchers: [LauncherEntry],
        alarms: [Alarm],
        conversations: [Conversation],
        exportedAt: Date = Date()
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.exportedAt = exportedAt
        self.generator = "Toolbox"
        self.templates = templates
        self.launchers = launchers
        self.alarms = alarms
        self.conversations = conversations
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case exportedAt
        case generator
        case templates
        case launchers
        case alarms
        case conversations
    }

    /// 宽松解码：老备份缺字段时按空数组处理，便于逐版本迁移。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        exportedAt = try container.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        generator = try container.decodeIfPresent(String.self, forKey: .generator) ?? "Toolbox"
        templates = try container.decodeIfPresent([TextTemplate].self, forKey: .templates) ?? []
        launchers = try container.decodeIfPresent([LauncherEntry].self, forKey: .launchers) ?? []
        alarms = try container.decodeIfPresent([Alarm].self, forKey: .alarms) ?? []
        conversations = try container.decodeIfPresent([Conversation].self, forKey: .conversations) ?? []
    }
}

// MARK: - 错误

enum ToolboxDataTransferError: LocalizedError {
    case invalidPath
    case invalidFile(String)
    case unsupportedVersion(Int)
    case corruptedData(String)
    case emptyBackup

    var errorDescription: String? {
        switch self {
        case .invalidPath:
            return "文件路径无效"
        case .invalidFile(let detail):
            return "不是有效的工具箱备份：\(detail)"
        case .unsupportedVersion(let version):
            return "备份版本 \(version) 高于当前支持版本 \(ToolboxExport.currentSchemaVersion)，请升级工具箱后再导入"
        case .corruptedData(let name):
            return "\(name)数据文件已损坏，无法导出"
        case .emptyBackup:
            return "备份文件里没有任何可导入的数据"
        }
    }
}

// MARK: - 数据文件位置

private enum DataFileLocations {
    static var alarmStore: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.alarm", isDirectory: true)
        return dir.appendingPathComponent("alarms.json")
    }
}

// MARK: - 跨进程数据导出 / 导入

/// 设置页（ToolboxMain）通过 DistributedNotificationCenter 请求常驻 Agent 执行导出/导入：
/// 各 store 都在 Agent 进程里，备份与替换必须在 Agent 侧完成。
///
/// 通知契约（两侧字符串必须一致，见 ToolboxMainApp.swift 的 DataTransferBridge）：
/// - 请求：exportRequest / importRequest，userInfo: requestID、path
/// - 回执：result，userInfo: requestID、ok、message
enum ToolboxDataTransfer {
    static let exportRequestNotification = Notification.Name("local.toolbox.dataTransfer.exportRequest")
    static let importRequestNotification = Notification.Name("local.toolbox.dataTransfer.importRequest")
    static let resultNotification = Notification.Name("local.toolbox.dataTransfer.result")
    /// Agent 进程内广播：数据文件已整体替换，运行中的 store 应重新读取。
    static let importAppliedNotification = Notification.Name("local.toolbox.dataTransfer.importApplied")

    static let requestIDKey = "requestID"
    static let pathKey = "path"
    static let okKey = "ok"
    static let messageKey = "message"

    private static var isActivated = false

    /// 由 PasteStore 在 Agent 启动路径上首次创建时调用，注册跨进程命令监听。
    static func activate() {
        guard !isActivated else { return }
        isActivated = true
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: exportRequestNotification, object: nil, queue: .main) { note in
            handle(note, isImport: false)
        }
        center.addObserver(forName: importRequestNotification, object: nil, queue: .main) { note in
            handle(note, isImport: true)
        }
    }

    // MARK: 命令分发

    private static func handle(_ note: Notification, isImport: Bool) {
        let userInfo = note.userInfo ?? [:]
        let requestID = userInfo[requestIDKey] as? String ?? ""
        let path = userInfo[pathKey] as? String ?? ""
        guard !requestID.isEmpty else { return }

        do {
            guard !path.isEmpty else { throw ToolboxDataTransferError.invalidPath }
            let url = URL(fileURLWithPath: path)
            let message = isImport ? try performImport(from: url) : try performExport(to: url)
            postResult(requestID: requestID, ok: true, message: message)
        } catch {
            let detail = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            NSLog("ToolboxDataTransfer \(isImport ? "import" : "export") failed: \(error)")
            postResult(requestID: requestID, ok: false, message: detail)
        }
    }

    private static func postResult(requestID: String, ok: Bool, message: String) {
        DistributedNotificationCenter.default().postNotificationName(
            resultNotification,
            object: nil,
            userInfo: [
                requestIDKey: requestID,
                okKey: ok ? 1 : 0,
                messageKey: message,
            ],
            deliverImmediately: true
        )
    }

    // MARK: 导出

    /// 导出全部业务数据到指定 JSON（内部与自检直接调用；设置页经由通知触发）。
    static func performExport(to url: URL) throws -> String {
        let templates = try loadArray([TextTemplate].self, from: PasteStore.dataFileURL, name: "模板")
        let launchers = try loadArray([LauncherEntry].self, from: LauncherStore.dataFileURL, name: "快捷方式")
        let alarms = AlarmStore.shared.alarms
        let conversations = AIChatStore.shared.conversations

        // ToolboxExport 只包含业务数据，结构体里没有任何 API Key / Keychain 字段。
        let export = ToolboxExport(
            templates: templates,
            launchers: launchers,
            alarms: alarms,
            conversations: conversations
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(export)
        try data.write(to: url, options: .atomic)

        return "导出完成：模板 \(templates.count)、快捷方式 \(launchers.count)、闹钟 \(alarms.count)、AI 对话 \(conversations.count)（不含 API Key）"
    }

    private static func loadArray<Element: Codable>(
        _ type: [Element].Type,
        from url: URL,
        name: String
    ) throws -> [Element] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        guard let loaded = StoreFile.load(type, from: url) else {
            throw ToolboxDataTransferError.corruptedData(name)
        }
        return loaded
    }

    // MARK: 导入

    /// 校验并整体替换各 store 数据（内部与自检直接调用；设置页经由通知触发）。
    static func performImport(from url: URL) throws -> String {
        let raw = try Data(contentsOf: url)
        let export: ToolboxExport
        do {
            export = try JSONDecoder().decode(ToolboxExport.self, from: raw)
        } catch {
            throw ToolboxDataTransferError.invalidFile(error.localizedDescription)
        }

        guard export.schemaVersion >= 1,
              export.schemaVersion <= ToolboxExport.currentSchemaVersion
        else {
            throw ToolboxDataTransferError.unsupportedVersion(export.schemaVersion)
        }

        let templates = sanitizedTemplates(export.templates)
        let launchers = sanitizedLaunchers(export.launchers)
        let alarms = sanitizedAlarms(export.alarms)
        let conversations = sanitizedConversations(export.conversations)

        guard !(templates.isEmpty && launchers.isEmpty && alarms.isEmpty && conversations.isEmpty) else {
            throw ToolboxDataTransferError.emptyBackup
        }

        // 1) 模板 / 快捷方式：整体替换文件，再通知运行中的 store 自行 reload。
        try PasteStore.writeImportedTemplates(templates)
        try LauncherStore.writeImportedEntries(launchers)
        // 2) 闹钟：AlarmStore.alarms 是 private(set)，写完文件后调用它的 load() 替换内存。
        try StoreFile.save(alarms, to: DataFileLocations.alarmStore)
        // 3) AI 对话：AIChatStore 是共享单例，直接替换数组再持久化。
        let chat = AIChatStore.shared
        chat.streamingConversationID = nil
        chat.conversations = conversations
        chat.activeID = conversations.first?.id
        chat.persist()

        // 文件写好后再通知面板侧 store 重新读取。
        NotificationCenter.default.post(name: importAppliedNotification, object: nil)
        AlarmStore.shared.load()
        if conversations.isEmpty {
            chat.newConversation()
        }

        return "导入完成：模板 \(templates.count)、快捷方式 \(launchers.count)、闹钟 \(alarms.count)、AI 对话 \(conversations.count)"
    }

    // MARK: 导入校验 / 清洗

    private static func sanitizedTemplates(_ raw: [TextTemplate]) -> [TextTemplate] {
        var seen = Set<UUID>()
        return raw.compactMap { source in
            var template = source
            template.title = template.title.trimmingCharacters(in: .whitespacesAndNewlines)
            template.content = template.content.trimmingCharacters(in: .whitespacesAndNewlines)
            template.group = TextTemplate.normalizedGroup(template.group)
            guard !template.content.isEmpty else { return nil }
            if template.title.isEmpty { template.title = String(template.content.prefix(16)) }
            guard seen.insert(template.id).inserted else { return nil }
            return template
        }
    }

    private static func sanitizedLaunchers(_ raw: [LauncherEntry]) -> [LauncherEntry] {
        var seen = Set<UUID>()
        return raw.compactMap { source in
            var entry = source
            entry.target = entry.target.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.name = entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            entry.group = LauncherEntry.normalizedGroup(entry.group)
            guard !entry.target.isEmpty else { return nil }
            if entry.name.isEmpty { entry.name = entry.target }
            guard seen.insert(entry.id).inserted else { return nil }
            return entry
        }
    }

    private static func sanitizedAlarms(_ raw: [Alarm]) -> [Alarm] {
        var seen = Set<UUID>()
        return raw.compactMap { source in
            var alarm = source
            alarm.title = alarm.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if alarm.title.isEmpty { alarm.title = "闹钟" }
            alarm.repeatWeekdays = Array(Set(alarm.repeatWeekdays))
                .filter { (1...7).contains($0) }
                .sorted()
            alarm.countdownSeconds = max(alarm.countdownSeconds, 1)
            alarm.periodicInterval = max(alarm.periodicInterval, 1)
            alarm.popupDuration = min(max(alarm.popupDuration, 3), 120)
            if !alarm.isEnabled {
                alarm.fireDate = nil
            } else if alarm.fireDate == nil {
                alarm.refreshFireDate()
            }
            guard seen.insert(alarm.id).inserted else { return nil }
            return alarm
        }
    }

    private static func sanitizedConversations(_ raw: [Conversation]) -> [Conversation] {
        var seen = Set<UUID>()
        return raw.compactMap { source in
            var conversation = source
            conversation.title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
            conversation.messages = conversation.messages.compactMap { source in
                var message = source
                message.text = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if message.status == .streaming {
                    // 备份里的半截流式消息按已完成处理；空占位直接丢弃。
                    guard !message.text.isEmpty else { return nil }
                    message.status = .completed
                }
                return message.text.isEmpty ? nil : message
            }
            if conversation.title.isEmpty { conversation.title = "导入的对话" }
            guard seen.insert(conversation.id).inserted else { return nil }
            return conversation
        }
    }
}
