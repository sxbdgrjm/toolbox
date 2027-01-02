import AppKit
import CryptoKit
import Foundation

// MARK: - 导出文件格式

/// 备份文件 schema 版本。导入时只接受 <= 当前版本的备份。
struct ToolboxExport: Codable {
    static let currentSchemaVersion = 1

    /// 单份备份文件大小上限（R2-08 / C21-01）。
    static let maxImportFileBytes = 50 * 1024 * 1024
    /// 导入数量上限（R2-08）：超过上限的部分在清洗阶段截断，避免超大数组拖垮界面。
    static let maxTemplates = 2000
    static let maxLaunchers = 2000
    static let maxAlarms = 1000
    static let maxConversations = 100
    static let maxMessagesPerConversation = 5000

    var schemaVersion: Int
    var exportedAt: Date
    var generator: String
    var templates: [TextTemplate]
    var launchers: [LauncherEntry]
    var alarms: [Alarm]
    var conversations: [Conversation]
    /// 导出时对四类业务数据计算的 SHA-256（十六进制），用于校验快照一致性与完整性。
    /// 旧备份没有该字段，导入时跳过校验。
    var snapshotSHA256: String?

    init(
        templates: [TextTemplate],
        launchers: [LauncherEntry],
        alarms: [Alarm],
        conversations: [Conversation],
        exportedAt: Date = Date(),
        snapshotSHA256: String? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.exportedAt = exportedAt
        self.generator = "Toolbox"
        self.templates = templates
        self.launchers = launchers
        self.alarms = alarms
        self.conversations = conversations
        self.snapshotSHA256 = snapshotSHA256
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case exportedAt
        case generator
        case templates
        case launchers
        case alarms
        case conversations
        case snapshotSHA256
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
        snapshotSHA256 = try container.decodeIfPresent(String.self, forKey: .snapshotSHA256)
    }
}

/// 快照校验值只覆盖业务数据本身，不覆盖导出时间 / 生成器等元数据。
private struct ToolboxExportSnapshotPayload: Encodable {
    let templates: [TextTemplate]
    let launchers: [LauncherEntry]
    let alarms: [Alarm]
    let conversations: [Conversation]
}

// MARK: - 错误

enum ToolboxDataTransferError: LocalizedError {
    case invalidPath
    case invalidFile(String)
    case unsupportedVersion(Int)
    case unsupportedLocalData(String, Int)
    case corruptedData(String)
    case emptyBackup
    case fileTooLarge(Int64)
    case transactionFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidPath:
            return "文件路径无效"
        case .invalidFile(let detail):
            return L10n.format("不是有效的工具箱备份：%@", L10n.t(detail))
        case .unsupportedVersion(let version):
            return L10n.format("备份版本 %lld 高于当前支持版本 %lld，请升级工具箱后再导入", version, ToolboxExport.currentSchemaVersion)
        case .unsupportedLocalData(let name, let version):
            return L10n.format("%@数据由更高版本（schema %lld）写入，当前版本无法读取；请升级工具箱后再导出", L10n.t(name), version)
        case .corruptedData(let name):
            return L10n.format("%@数据文件已损坏，无法导出", L10n.t(name))
        case .emptyBackup:
            return "备份文件里没有任何可导入的数据"
        case .fileTooLarge(let bytes):
            let limitMB = ToolboxExport.maxImportFileBytes / (1024 * 1024)
            let sizeMB = Double(bytes) / Double(1024 * 1024)
            return L10n.format("备份文件过大（%.1f MB），超过 %lld MB 上限，已拒绝导入", sizeMB, limitMB)
        case .transactionFailed(let detail):
            return L10n.format("导入失败：%@", L10n.t(detail))
        }
    }
}

// MARK: - 数据文件位置

private enum DataFileLocations {
    static var supportRoot: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox", isDirectory: true)
    }

    static var alarmStore: URL {
        supportRoot
            .appendingPathComponent("modules/com.toolbox.alarm", isDirectory: true)
            .appendingPathComponent("alarms.json")
    }

    /// AIChatStore 的持久化位置（与 AIChatStore.fileURL 保持一致）。
    static var chatStore: URL {
        supportRoot
            .appendingPathComponent("modules/com.toolbox.ai", isDirectory: true)
            .appendingPathComponent("conversations.json")
    }

    /// 导入事务的临时暂存目录（与目标文件同卷，move 为原子重命名）。
    static var stagingRoot: URL {
        supportRoot.appendingPathComponent("DataTransfer/staging", isDirectory: true)
    }

    /// 导入事务回滚用的原文件备份目录。
    static var backupRoot: URL {
        supportRoot.appendingPathComponent("DataTransfer/backups", isDirectory: true)
    }
}

// MARK: - 跨进程数据导出 / 导入（R2-02：带来源校验的 NSXPC）

/// 设置页（ToolboxMain）请求常驻 Agent 执行导出 / 导入：各 store 都在 Agent 进程里，备份与替换必须在 Agent 侧完成。
///
/// 传输契约（两侧必须一致，见 ToolboxMainApp.swift 的 DataTransferBridge）：
/// - 发现：仅通过 DistributedNotificationCenter 传「匿名 listener 的 endpoint」，
///   收到 `discover` 后 Agent 回 `listenerReady`（userInfo: endpoint = archived NSXPCListenerEndpoint）。
///   该通知不携带任何操作参数 / 回执，伪造它最多让主 App 连到一个会被代码签名校验拒绝的 listener。
/// - 请求：主 App 用 `NSXPCConnection(listenerEndpoint:)` 调用 `ToolboxDataTransferXPCProtocol`，
///   Agent 侧 listener 通过 `setConnectionCodeSigningRequirement` 只接受 `local.toolbox.main`；
///   主 App 连接也要求对端为 `local.toolbox.agent`。
/// - 回执：XPC reply (ok, message, echoedRequestID)，主 App 校验 echoedRequestID == requestID。
///   requestID 在 Agent 侧一次性使用（重复 ID 拒绝），不再监听任何分布式回执。
///
/// 说明：工程为 ad-hoc 签名，构建脚本固定 designated requirement 为 identifier "local.toolbox.main/agent"，
/// 因此这里的代码签名校验是 identifier 级别（与 TCC / 更新器同一信任模型）；能伪造同 identifier 的
/// 本机进程属于已知残余风险。
enum ToolboxDataTransfer {
    // 发现用通知（仅传 endpoint，不传参数 / 回执）
    static let discoverNotification = Notification.Name("local.toolbox.dataTransfer.discover")
    static let listenerReadyNotification = Notification.Name("local.toolbox.dataTransfer.listenerReady")
    static let endpointKey = "endpoint"
    static let endpointVersionKey = "version"
    static let endpointVersion = 1
    static let maxEndpointBytes = 64 * 1024

    /// Agent 进程内广播：数据文件已整体替换，运行中的 store 应重新读取。
    static let importAppliedNotification = Notification.Name("local.toolbox.dataTransfer.importApplied")

    static let mainBundleIdentifier = "local.toolbox.main"
    static let agentBundleIdentifier = "local.toolbox.agent"
    static let requestIDKey = "requestID"
    static let pathKey = "path"

    /// 导出入全部走这条串行队列（R3-07：Agent 侧串行执行，避免并发写同一批文件）。
    private static let transferGate = TransferSerialGate()
    /// 供测试 / 自检确认串行化相关状态，不参与业务逻辑。
    static let workQueueLabel = "local.toolbox.dataTransfer.work"

    private static var isActivated = false
    private static var listener: NSXPCListener?
    /// NSXPCListener.delegate 是 weak，必须由静态属性强持有。
    private static var listenerDelegate: ToolboxDataTransferListenerDelegate?
    private static var discoverObserver: NSObjectProtocol?

    private static let requestLock = NSLock()
    private static var processedRequestIDs: [String] = []
    private static let maxRememberedRequestIDs = 512

    /// 由 PasteStore 在 Agent 启动路径上首次创建时调用，注册 XPC listener 与 endpoint 发现。
    static func activate() {
        guard !isActivated else { return }
        isActivated = true

        let listener = NSXPCListener.anonymous()
        let delegate = ToolboxDataTransferListenerDelegate()
        listener.delegate = delegate
        // 只接受主 App 的请求（identifier 级别；ad-hoc 下与 TCC/更新器同一信任模型）。
        listener.setConnectionCodeSigningRequirement("identifier \"\(mainBundleIdentifier)\"")
        self.listener = listener
        self.listenerDelegate = delegate
        listener.resume()

        discoverObserver = DistributedNotificationCenter.default().addObserver(
            forName: discoverNotification,
            object: nil,
            queue: .main
        ) { _ in
            publishListenerEndpoint()
        }
        publishListenerEndpoint()
    }

    /// 把匿名 listener 的 endpoint 广播给主 App（仅用于发现，不含参数 / 回执）。
    private static func publishListenerEndpoint() {
        guard let listener else { return }
        do {
            let data = try NSKeyedArchiver.archivedData(
                withRootObject: listener.endpoint,
                requiringSecureCoding: true
            )
            guard data.count <= maxEndpointBytes else { return }
            DistributedNotificationCenter.default().postNotificationName(
                listenerReadyNotification,
                object: nil,
                userInfo: [endpointKey: data, endpointVersionKey: endpointVersion],
                deliverImmediately: true
            )
        } catch {
            #if DEBUG
            NSLog("ToolboxDataTransfer: endpoint archive failed (\(type(of: error)))")
            #endif
        }
    }

    // MARK: 请求编号（一次性）

    static func claimRequestID(_ raw: String) -> Bool {
        guard !raw.isEmpty, raw.count <= 128, UUID(uuidString: raw) != nil else { return false }
        requestLock.lock()
        defer { requestLock.unlock() }
        guard !processedRequestIDs.contains(raw) else { return false }
        processedRequestIDs.append(raw)
        if processedRequestIDs.count > maxRememberedRequestIDs {
            processedRequestIDs.removeFirst(processedRequestIDs.count - maxRememberedRequestIDs)
        }
        return true
    }

    // MARK: 导出

    /// 导出全部业务数据到指定 JSON（内部与自检直接调用；设置页经由 XPC 触发）。
    /// 快照在同一主线程临界区一次性读取（C01-05），再做后台编码 / 写盘（C15-01）。
    static func performExport(to url: URL) throws -> String {
        let target = try validatedExportURL(url)
        let snapshot = try captureSnapshot()

        let digest = try snapshotDigest(
            templates: snapshot.templates,
            launchers: snapshot.launchers,
            alarms: snapshot.alarms,
            conversations: snapshot.conversations
        )
        // ToolboxExport 只包含业务数据，结构体里没有任何 API Key / Keychain 字段。
        let export = ToolboxExport(
            templates: snapshot.templates,
            launchers: snapshot.launchers,
            alarms: snapshot.alarms,
            conversations: snapshot.conversations,
            snapshotSHA256: digest
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(export)
        try data.write(to: target, options: .atomic)

        return L10n.format("导出完成：模板 %lld、快捷方式 %lld、闹钟 %lld、AI 对话 %lld（不含 API Key）", snapshot.templates.count, snapshot.launchers.count, snapshot.alarms.count, snapshot.conversations.count)
    }

    private struct ExportSnapshot {
        let templates: [TextTemplate]
        let launchers: [LauncherEntry]
        let alarms: [Alarm]
        let conversations: [Conversation]
    }

    /// 在与 store 变更相同的主线程临界区里一次性读取四类数据，避免磁盘与内存跨时点混合（C01-05）。
    /// 模板 / 快捷方式优先取运行中的 store 内存值；store 尚未创建（例如测试）才回退到磁盘。
    private static func captureSnapshot() throws -> ExportSnapshot {
        try onMain {
            let templates: [TextTemplate]
            if let current = PasteStore.current {
                templates = current.templates
            } else {
                templates = try loadArray([TextTemplate].self, from: PasteStore.dataFileURL, name: "模板")
            }

            let launchers: [LauncherEntry]
            if let current = LauncherStore.current {
                launchers = current.entries
            } else {
                launchers = try loadArray([LauncherEntry].self, from: LauncherStore.dataFileURL, name: "快捷方式")
            }

            let alarms = AlarmStore.shared.alarms
            let conversations = AIChatStore.shared.conversations
            return ExportSnapshot(
                templates: templates,
                launchers: launchers,
                alarms: alarms,
                conversations: conversations
            )
        }
    }

    private static func snapshotDigest(
        templates: [TextTemplate],
        launchers: [LauncherEntry],
        alarms: [Alarm],
        conversations: [Conversation]
    ) throws -> String {
        let payload = ToolboxExportSnapshotPayload(
            templates: templates,
            launchers: launchers,
            alarms: alarms,
            conversations: conversations
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(payload)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func loadArray<Element: Codable>(
        _ type: [Element].Type,
        from url: URL,
        name: String
    ) throws -> [Element] {
        switch StoreFile.loadResult(type, from: url) {
        case .missing:
            return []
        case .loaded(let loaded):
            return loaded
        case .corrupt:
            throw ToolboxDataTransferError.corruptedData(name)
        case .unsupportedVersion(let version):
            throw ToolboxDataTransferError.unsupportedLocalData(name, version)
        }
    }

    // MARK: 导入

    /// 同步导入入口：供自检 / 内部直接调用；XPC 路径走 `performImportAsync`（会先取消并等待旧流结束）。
    static func performImport(from url: URL) throws -> String {
        let plan = try prepareImport(from: url)
        return try onMain { try commitImport(plan) }
    }

    /// 生产导入入口（XPC 调用）：后台读文件 / 解码 / 清洗 / 写暂存，
    /// 取消并等待旧 AI 流式任务结束后，再回主线程提交（C15-01 / P3-02 / C15-02）。
    static func performImportAsync(from url: URL) async throws -> String {
        // 非 actor 隔离的 async 函数在通用执行器上运行；大文件解码不会占用主线程。
        let plan = try prepareImport(from: url)
        await cancelStreamingIfNeeded()
        return try await MainActor.run {
            try commitImport(plan)
        }
    }

    /// 导入前显式取消旧 AI 流式任务并等待其收尾（P3-02 / C15-02）。
    /// AIChatStore 用流式代次保证旧任务的收尾 / delta 不会清掉或污染导入后的新状态。
    @MainActor
    private static func cancelStreamingIfNeeded() async {
        await AIChatStore.shared.cancelStreamingAndWait()
    }

    private struct ImportPlan {
        let templates: [TextTemplate]
        let launchers: [LauncherEntry]
        let alarms: [Alarm]
        let conversations: [Conversation]
        let notes: [String]
    }

    /// 后台阶段：校验大小 / schema / 摘要，解码、清洗并应用数量上限。不触碰任何 store 或磁盘原文件。
    private static func prepareImport(from url: URL) throws -> ImportPlan {
        let file = try validatedImportFile(url)
        let raw: Data
        do {
            let handle = try FileHandle(forReadingFrom: file.url)
            defer { try? handle.close() }
            // 有界读取：即使文件在校验后被追加，也最多读上限 + 1 字节（C21-01）。
            raw = try handle.read(upToCount: ToolboxExport.maxImportFileBytes + 1) ?? Data()
        } catch {
            throw ToolboxDataTransferError.invalidFile("无法读取备份文件")
        }
        guard raw.count <= ToolboxExport.maxImportFileBytes else {
            throw ToolboxDataTransferError.fileTooLarge(Int64(raw.count))
        }

        let export: ToolboxExport
        do {
            export = try JSONDecoder().decode(ToolboxExport.self, from: raw)
        } catch {
            throw ToolboxDataTransferError.invalidFile("JSON 解析失败")
        }

        guard export.schemaVersion >= 1,
              export.schemaVersion <= ToolboxExport.currentSchemaVersion
        else {
            throw ToolboxDataTransferError.unsupportedVersion(export.schemaVersion)
        }

        // 新导出的备份带内容摘要；校验通过才继续（防截断 / 半写入 / 被随意改动）。
        if let expected = export.snapshotSHA256 {
            let actual = try snapshotDigest(
                templates: export.templates,
                launchers: export.launchers,
                alarms: export.alarms,
                conversations: export.conversations
            )
            guard actual == expected else {
                throw ToolboxDataTransferError.invalidFile("内容校验值不匹配，备份可能已损坏或被修改")
            }
        }

        var notes: [String] = []

        var rawTemplates = export.templates
        if rawTemplates.count > ToolboxExport.maxTemplates {
            rawTemplates = Array(rawTemplates.prefix(ToolboxExport.maxTemplates))
            notes.append(L10n.format("模板超过上限 %lld，仅导入前 %lld 条", ToolboxExport.maxTemplates, rawTemplates.count))
        }
        var rawLaunchers = export.launchers
        if rawLaunchers.count > ToolboxExport.maxLaunchers {
            rawLaunchers = Array(rawLaunchers.prefix(ToolboxExport.maxLaunchers))
            notes.append(L10n.format("快捷方式超过上限 %lld，仅导入前 %lld 条", ToolboxExport.maxLaunchers, rawLaunchers.count))
        }
        var rawAlarms = export.alarms
        if rawAlarms.count > ToolboxExport.maxAlarms {
            rawAlarms = Array(rawAlarms.prefix(ToolboxExport.maxAlarms))
            notes.append(L10n.format("闹钟超过上限 %lld，仅导入前 %lld 条", ToolboxExport.maxAlarms, rawAlarms.count))
        }
        var rawConversations = export.conversations
        if rawConversations.count > ToolboxExport.maxConversations {
            rawConversations = Array(rawConversations.prefix(ToolboxExport.maxConversations))
            notes.append(L10n.format("AI 对话超过上限 %lld，仅导入前 %lld 条", ToolboxExport.maxConversations, rawConversations.count))
        }

        let templates = sanitizedTemplates(rawTemplates)
        let launchers = sanitizedLaunchers(rawLaunchers)
        let alarmResult = sanitizedAlarms(rawAlarms)
        let conversations = sanitizedConversations(rawConversations)

        if alarmResult.ignoredMedia > 0 {
            notes.append(L10n.format("已忽略 %lld 项无效音频 / 图片设置", alarmResult.ignoredMedia))
        }

        guard !(templates.isEmpty && launchers.isEmpty && alarmResult.alarms.isEmpty && conversations.isEmpty) else {
            throw ToolboxDataTransferError.emptyBackup
        }

        return ImportPlan(
            templates: templates,
            launchers: launchers,
            alarms: alarmResult.alarms,
            conversations: conversations,
            notes: notes
        )
    }

    /// 主线程提交阶段（C01-01）：先把四类数据完整写入暂存文件，全部成功后才逐模块替换；
    /// 任一模块替换失败就回滚已替换模块并明确报告，最后再同步内存 store 与系统通知（P2-10）。
    @MainActor
    private static func commitImport(_ plan: ImportPlan) throws -> String {
        let fm = FileManager.default
        let chat = AIChatStore.shared

        let staging = DataFileLocations.stagingRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let backupRoot = DataFileLocations.backupRoot.appendingPathComponent(UUID().uuidString, isDirectory: true)
        var keepBackupRoot = false
        defer {
            try? fm.removeItem(at: staging)
            if !keepBackupRoot { try? fm.removeItem(at: backupRoot) }
        }

        let pairs: [(label: String, staged: URL, target: URL)] = [
            ("模板", staging.appendingPathComponent("templates.json"), PasteStore.dataFileURL),
            ("快捷方式", staging.appendingPathComponent("launchers.json"), LauncherStore.dataFileURL),
            ("闹钟", staging.appendingPathComponent("alarms.json"), DataFileLocations.alarmStore),
            ("AI 对话", staging.appendingPathComponent("conversations.json"), DataFileLocations.chatStore),
        ]

        // 1) 全部模块先编码并写入暂存文件；任何一步失败都不会触碰现有数据。
        do {
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            try StoreFile.save(plan.templates, to: pairs[0].staged)
            try StoreFile.save(plan.launchers, to: pairs[1].staged)
            try StoreFile.save(plan.alarms, to: pairs[2].staged)
            try StoreFile.save(plan.conversations, to: pairs[3].staged)
        } catch {
            throw ToolboxDataTransferError.transactionFailed(L10n.format("准备临时文件失败（%@），未改动现有数据", L10n.t(error.localizedDescription)))
        }

        do {
            try fm.createDirectory(at: backupRoot, withIntermediateDirectories: true)
        } catch {
            throw ToolboxDataTransferError.transactionFailed(L10n.format("无法创建回滚备份目录（%@），未改动现有数据", L10n.t(error.localizedDescription)))
        }

        // 2) 逐模块替换：原文件先移到备份目录，再把暂存文件原子移入；失败按记录回滚。
        struct CommittedModule {
            let label: String
            let target: URL
            let backup: URL?
        }
        var committed: [CommittedModule] = []
        var currentLabel = ""
        var currentTarget: URL?
        var currentBackup: URL?

        do {
            for pair in pairs {
                currentLabel = pair.label
                currentTarget = pair.target
                currentBackup = nil
                try fm.createDirectory(at: pair.target.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: pair.target.path) {
                    let backup = backupRoot.appendingPathComponent("\(UUID().uuidString)-\(pair.target.lastPathComponent)")
                    try fm.moveItem(at: pair.target, to: backup)
                    currentBackup = backup
                }
                try fm.moveItem(at: pair.staged, to: pair.target)
                committed.append(CommittedModule(label: pair.label, target: pair.target, backup: currentBackup))
                currentBackup = nil
            }
        } catch {
            var rollbackFailures: [String] = []

            // 当前模块：原文件可能已移入备份，需放回原位。
            if let currentTarget, let currentBackup {
                do {
                    if fm.fileExists(atPath: currentTarget.path) { try fm.removeItem(at: currentTarget) }
                    if fm.fileExists(atPath: currentBackup.path) {
                        try fm.moveItem(at: currentBackup, to: currentTarget)
                    }
                } catch {
                    rollbackFailures.append(currentLabel)
                }
            }

            for item in committed.reversed() {
                do {
                    if fm.fileExists(atPath: item.target.path) { try fm.removeItem(at: item.target) }
                    if let backup = item.backup, fm.fileExists(atPath: backup.path) {
                        try fm.moveItem(at: backup, to: item.target)
                    }
                } catch {
                    rollbackFailures.append(item.label)
                }
            }

            if rollbackFailures.isEmpty {
                let restored = committed.map(\.label)
                let rollbackText = restored.isEmpty
                    ? L10n.t("未改动现有数据")
                    : L10n.format("已回滚%@，原有数据未被替换", L10n.list(restored.map(L10n.t)))
                throw ToolboxDataTransferError.transactionFailed(
                    L10n.format("%@数据写入失败（%@）；%@", L10n.t(currentLabel), L10n.t(error.localizedDescription), rollbackText)
                )
            } else {
                keepBackupRoot = true
                throw ToolboxDataTransferError.transactionFailed(
                    L10n.format("%@数据写入失败（%@）；回滚未完成：%@可能已改变，原数据备份保留在 %@", L10n.t(currentLabel), error.localizedDescription, L10n.list(rollbackFailures.map(L10n.t)), backupRoot.path)
                )
            }
        }

        // 3) 四个文件已全部替换成功；同步运行中的内存 store（仍在主线程）。
        PasteStore.current?.load()
        LauncherStore.current?.load()
        NotificationCenter.default.post(name: importAppliedNotification, object: nil)
        AlarmStore.shared.load()
        // P2-10：导入替换闹钟后立刻对齐系统通知（含清理旧闹钟遗留的通知）。
        AlarmCenter.shared.rescheduleNotifications()

        // 4) AI 对话：replaceAll 内部会取消旧流并保留仍存在的原 activeID（C15-02）；
        //    空备份时新建占位对话。
        if plan.conversations.isEmpty {
            chat.replaceAll(with: [])
            chat.newConversation()
        } else {
            chat.replaceAll(with: plan.conversations)
        }

        try? fm.removeItem(at: backupRoot)

        var message = L10n.format("导入完成：模板 %lld、快捷方式 %lld、闹钟 %lld、AI 对话 %lld", plan.templates.count, plan.launchers.count, plan.alarms.count, plan.conversations.count)
        if !plan.notes.isEmpty {
            message += L10n.effectiveLanguage == .en ? ". " + plan.notes.joined(separator: ". ") : "；" + plan.notes.joined(separator: "；")
        }
        return message
    }

    // MARK: 导入校验 / 清洗

    private static func sanitizedTemplates(_ raw: [TextTemplate]) -> [TextTemplate] {
        var seen = Set<UUID>()
        return raw.compactMap { source in
            var template = source
            template.title = template.title.trimmingCharacters(in: .whitespacesAndNewlines)
            template.group = TextTemplate.normalizedGroup(template.group)
            // C01-04：只用 trim 判断“是否为空”，实际保存保留正文原始空白 / 代码块缩进。
            guard !template.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            if template.title.isEmpty {
                let derived = String(template.content.prefix(16)).trimmingCharacters(in: .whitespacesAndNewlines)
                template.title = derived.isEmpty ? "未命名模板" : derived
            }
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

    /// R3-05：闹钟字段统一交给 `Alarm.normalizeInPlace()` 清洗（与编辑器 / 播放器共用同一套白名单）；
    /// 这里只额外统计会被清空的无效媒体设置，用于在导入回执里提示用户。
    private static func sanitizedAlarms(_ raw: [Alarm]) -> (alarms: [Alarm], ignoredMedia: Int) {
        var seen = Set<UUID>()
        var ignoredMedia = 0

        let alarms: [Alarm] = raw.compactMap { source in
            var alarm = source

            // 统计 normalize 会清空的无效路径 / 预设（normalize 后无法再区分“原本为空”）。
            if let preset = alarm.soundPreset, !AlarmMediaPolicy.isValidSoundPreset(preset) {
                ignoredMedia += 1
            }
            if let path = alarm.soundPath, !AlarmMediaPolicy.isAllowedPath(path, kind: .audio) {
                ignoredMedia += 1
            }
            if let path = alarm.mainImagePath, !AlarmMediaPolicy.isAllowedPath(path, kind: .image) {
                ignoredMedia += 1
            }
            if alarm.background.kind == .image,
               let path = alarm.background.imagePath,
               !AlarmMediaPolicy.isAllowedPath(path, kind: .image) {
                ignoredMedia += 1
            }

            alarm.normalizeInPlace()
            if alarm.title.isEmpty { alarm.title = "闹钟" }

            if !alarm.isEnabled {
                alarm.fireDate = nil
            } else if alarm.fireDate == nil {
                alarm.refreshFireDate()
            }
            guard seen.insert(alarm.id).inserted else { return nil }
            return alarm
        }
        return (alarms, ignoredMedia)
    }

    private static func sanitizedConversations(_ raw: [Conversation]) -> [Conversation] {
        var seen = Set<UUID>()
        return raw.compactMap { source in
            var conversation = source
            conversation.title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
            conversation.messages = conversation.messages
                .prefix(ToolboxExport.maxMessagesPerConversation)
                .compactMap { source in
                    var message = source
                    // C01-04：保留消息原文（含首尾空白 / 代码块缩进），只用 trim 判空。
                    let trimmedText = message.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let hasText = !trimmedText.isEmpty
                    let hasReasoning = !(message.reasoning ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .isEmpty
                    if message.status == .streaming {
                        // 备份里的半截流式消息按已完成处理；空占位直接丢弃。
                        guard hasText || hasReasoning else { return nil }
                        message.status = .completed
                        return message
                    }
                    guard hasText || hasReasoning else { return nil }
                    return message
                }
            if conversation.title.isEmpty { conversation.title = "导入的对话" }
            guard seen.insert(conversation.id).inserted else { return nil }
            return conversation
        }
    }

    // MARK: 路径 / 大小校验（R2-02 / R2-08 / C21-01）

    /// 备份文件名必须为 .json；拒绝指向系统关键目录的路径，避免被诱导覆盖系统文件。
    private static func validatedTransferURL(_ url: URL) throws -> URL {
        guard url.isFileURL else { throw ToolboxDataTransferError.invalidPath }
        let standardized = url.standardizedFileURL
        let path = standardized.path
        guard path.hasPrefix("/"), !path.contains("\0") else {
            throw ToolboxDataTransferError.invalidPath
        }
        guard standardized.pathExtension.lowercased() == "json" else {
            throw ToolboxDataTransferError.invalidPath
        }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let forbiddenPrefixes = ["/System/", "/usr/", "/bin/", "/sbin/", "/etc/", "/private/etc/"]
        guard !forbiddenPrefixes.contains(where: { resolved.hasPrefix($0) }) else {
            throw ToolboxDataTransferError.invalidPath
        }
        return standardized
    }

    private static func validatedExportURL(_ url: URL) throws -> URL {
        let standardized = try validatedTransferURL(url)
        let parent = standardized.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw ToolboxDataTransferError.invalidPath
        }
        var targetIsDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: standardized.path, isDirectory: &targetIsDirectory),
           targetIsDirectory.boolValue {
            throw ToolboxDataTransferError.invalidPath
        }
        return standardized
    }

    private static func validatedImportFile(_ url: URL) throws -> (url: URL, size: Int64) {
        let standardized = try validatedTransferURL(url)
        let resolved = standardized.resolvingSymlinksInPath()
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: resolved.path),
              let type = attributes[.type] as? FileAttributeType,
              type == .typeRegular,
              let size = (attributes[.size] as? NSNumber)?.int64Value else {
            throw ToolboxDataTransferError.invalidFile("找不到可读取的备份文件")
        }
        guard size <= Int64(ToolboxExport.maxImportFileBytes) else {
            throw ToolboxDataTransferError.fileTooLarge(size)
        }
        return (resolved, size)
    }

    // MARK: 日志（C22-01：不记录路径、标题、正文或原始错误描述）

    static func logFailure(isImport: Bool, error: Error, requestID: String) {
        let category: String
        if let transferError = error as? ToolboxDataTransferError {
            switch transferError {
            case .invalidPath: category = "invalidPath"
            case .invalidFile: category = "invalidFile"
            case .unsupportedVersion: category = "unsupportedVersion"
            case .unsupportedLocalData: category = "unsupportedLocalData"
            case .corruptedData: category = "corruptedData"
            case .emptyBackup: category = "emptyBackup"
            case .fileTooLarge: category = "fileTooLarge"
            case .transactionFailed: category = "transactionFailed"
            }
        } else {
            category = "other"
        }
        #if DEBUG
        NSLog(
            "ToolboxDataTransfer %@ failed [%@] (request %@)",
            isImport ? "import" : "export",
            category,
            String(requestID.prefix(8))
        )
        #else
        NSLog("ToolboxDataTransfer %@ failed: %@", isImport ? "import" : "export", category)
        #endif
    }

    // MARK: 主线程桥

    /// 在主线程执行（主线程内直接执行；后台线程同步切回主线程）。
    /// 自检 / 内部直接调用导出导入时可能已在主线程，不能无条件 `DispatchQueue.main.sync`。
    private static func onMain<T>(_ body: @MainActor () throws -> T) rethrows -> T {
        if Thread.isMainThread {
            return try MainActor.assumeIsolated { try body() }
        }
        return try DispatchQueue.main.sync {
            try MainActor.assumeIsolated { try body() }
        }
    }
}

// MARK: - NSXPC 契约（两侧必须保持同名同签名）

@objc(ToolboxDataTransferXPCProtocol)
protocol ToolboxDataTransferXPCProtocol: NSObjectProtocol {
    /// 回执：(ok, message, echoedRequestID)。主 App 必须校验 echoedRequestID。
    func exportData(toPath path: String, requestID: String, reply: @escaping (Bool, String, String) -> Void)
    func importData(fromPath path: String, requestID: String, reply: @escaping (Bool, String, String) -> Void)
}

private final class ToolboxDataTransferListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: ToolboxDataTransferXPCProtocol.self)
        newConnection.exportedObject = ToolboxDataTransferXPCService()
        newConnection.resume()
        return true
    }
}

private final class ToolboxDataTransferXPCService: NSObject, ToolboxDataTransferXPCProtocol {
    func exportData(toPath path: String, requestID: String, reply: @escaping (Bool, String, String) -> Void) {
        handle(isImport: false, path: path, requestID: requestID, reply: reply)
    }

    func importData(fromPath path: String, requestID: String, reply: @escaping (Bool, String, String) -> Void) {
        handle(isImport: true, path: path, requestID: requestID, reply: reply)
    }

    private func handle(
        isImport: Bool,
        path: String,
        requestID: String,
        reply: @escaping (Bool, String, String) -> Void
    ) {
        guard ToolboxDataTransfer.claimRequestID(requestID) else {
            reply(false, "请求编号无效或重复，已忽略", requestID)
            return
        }
        guard path.hasPrefix("/"), path.count <= 4096, !path.contains("\0") else {
            reply(false, "文件路径无效", requestID)
            return
        }

        // 操作放到后台、经串行闸门执行；大文件解码 / 写盘不阻塞主线程，也不并发写同一批文件。
        Task.detached(priority: .userInitiated) {
            await ToolboxDataTransfer.transferGateForService.acquire()
            let outcome: Result<String, Error>
            do {
                let url = URL(fileURLWithPath: path)
                let message: String
                if isImport {
                    message = try await ToolboxDataTransfer.performImportAsync(from: url)
                } else {
                    message = try ToolboxDataTransfer.performExport(to: url)
                }
                outcome = .success(message)
            } catch {
                outcome = .failure(error)
            }
            await ToolboxDataTransfer.transferGateForService.release()

            switch outcome {
            case .success(let message):
                reply(true, message, requestID)
            case .failure(let error):
                let detail = (error as? LocalizedError)?.errorDescription ?? "操作失败"
                ToolboxDataTransfer.logFailure(isImport: isImport, error: error, requestID: requestID)
                reply(false, detail, requestID)
            }
        }
    }
}

// MARK: - 串行闸门

/// 简易异步串行闸门：保证导入 / 导出同一时刻只执行一个（R3-07）。
private final class TransferSerialGate: @unchecked Sendable {
    private let lock = NSLock()
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if busy {
                waiters.append(continuation)
                lock.unlock()
            } else {
                busy = true
                lock.unlock()
                continuation.resume()
            }
        }
    }

    func release() {
        lock.lock()
        if waiters.isEmpty {
            busy = false
            lock.unlock()
        } else {
            let next = waiters.removeFirst()
            lock.unlock()
            next.resume()
        }
    }
}

extension ToolboxDataTransfer {
    fileprivate static let transferGateForService = TransferSerialGate()
}
