import AppKit
import SwiftUI

struct ChatMessage: Identifiable, Codable, Hashable {
    enum Role: String, Codable {
        case user
        case assistant
        case system
    }

    enum Status: String, Codable {
        case streaming
        case completed
        case failed
    }

    let id: UUID
    let role: Role
    var text: String
    let date: Date
    var status: Status
    /// 推理模型的思考过程（reasoning_content），与正文分开存、分开显示。
    var reasoning: String?

    init(
        id: UUID = UUID(),
        role: Role,
        text: String,
        date: Date = Date(),
        status: Status = .completed,
        reasoning: String? = nil
    ) {
        self.id = id
        self.role = role
        self.text = text
        self.date = date
        self.status = status
        self.reasoning = reasoning
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case role
        case text
        case date
        case status
        case reasoning
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        role = try container.decode(Role.self, forKey: .role)
        text = try container.decode(String.self, forKey: .text)
        date = try container.decode(Date.self, forKey: .date)
        status = try container.decodeIfPresent(Status.self, forKey: .status) ?? .completed
        // 旧对话没有该字段，必须可缺省
        reasoning = try container.decodeIfPresent(String.self, forKey: .reasoning)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(role, forKey: .role)
        try container.encode(text, forKey: .text)
        try container.encode(date, forKey: .date)
        try container.encode(status, forKey: .status)
        try container.encodeIfPresent(reasoning, forKey: .reasoning)
    }
}

struct Conversation: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var messages: [ChatMessage]
    var updatedAt: Date

    init(id: UUID = UUID(), title: String, messages: [ChatMessage] = [], updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.messages = messages
        self.updatedAt = updatedAt
    }
}

/// AI 对话的本地存储：最多保留 100 条对话。
final class AIChatStore: ObservableObject {
    static let maxConversations = 100

    /// 流式回复节流落盘间隔（R3-10）：每 2 秒或每累计 500 字符写一次，
    /// Agent 被杀 / 更新重启时最多丢最近约 2 秒的内容。
    static let streamingPersistInterval: TimeInterval = 2
    static let streamingPersistCharacters = 500

    static let shared = AIChatStore()

    @Published var conversations: [Conversation] = []
    @Published var activeID: UUID?
    /// 流式任务归属 store，而不是视图；收起面板/切模块不中断。
    @Published var streamingConversationID: UUID?

    // 重试按钮只对应产生横幅的那一次请求，切换会话或导入备份后不能误删其它回答。
    struct StreamFailure: Equatable {
        let conversationID: UUID
        let questionID: UUID
        let partialID: UUID?
        let message: String
    }
    @Published private(set) var streamFailure: StreamFailure?

    func recordFailure(in id: UUID, questionID: UUID, partialID: UUID?, message: String) {
        streamFailure = StreamFailure(conversationID: id, questionID: questionID, partialID: partialID, message: message)
    }

    var retryableFailure: StreamFailure? {
        guard streamingConversationID == nil, let failure = streamFailure,
              activeID == failure.conversationID, let messages = active?.messages else { return nil }
        var tail = messages[...]
        if let partial = failure.partialID {
            guard let last = tail.last, last.id == partial, last.role == .assistant,
                  last.status == .failed else { return nil }
            tail = tail.dropLast()
        }
        guard tail.last?.role == .user, tail.last?.id == failure.questionID else { return nil }
        return failure
    }

    func prepareRetry(_ failure: StreamFailure) -> Bool {
        guard retryableFailure == failure else { return false }
        streamFailure = nil
        if let partial = failure.partialID {
            removeMessage(in: failure.conversationID, id: partial)
        }
        return true
    }
    /// 加载失败提示（损坏且备份失败 / 数据版本过高）；非 nil 时不会覆盖原文件。
    @Published private(set) var loadError: String?
    var streamTask: Task<Void, Never>?

    /// 流式任务代次：取消 / 开始新任务时递增；旧任务收尾不会误清新任务状态（C06-05 / C15-02）。
    private(set) var streamGeneration = 0
    /// 数据文件不可写（损坏且备份失败、或版本高于当前）：persist 一律跳过，避免覆盖原文件。
    private var writeBlocked = false
    private var lastStreamingPersistAt = Date.distantPast
    private var lastStreamingPersistedCharacters = 0
    private var terminationObserver: NSObjectProtocol?

    private let fileURLOverride: URL?

    private var fileURL: URL {
        if let fileURLOverride {
            return fileURLOverride
        }
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.ai", isDirectory: true)
        return dir.appendingPathComponent("conversations.json")
    }

    init(fileURL: URL? = nil) {
        fileURLOverride = fileURL
        load()
        if conversations.isEmpty {
            newConversation()
        }
        if activeID == nil {
            activeID = conversations.first?.id
        }
        // R3-10：Agent 正常退出 / 更新重启时强制落盘已经收到的流式内容。
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.persistNow()
        }
    }

    deinit {
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
        }
    }

    var active: Conversation? {
        conversations.first { $0.id == activeID }
    }

    func load() {
        loadError = nil
        writeBlocked = false
        switch StoreFile.loadResult([Conversation].self, from: fileURL) {
        case .missing:
            return
        case .loaded(var decoded):
            for index in decoded.indices {
                decoded[index].messages = decoded[index].messages.compactMap { message in
                    var message = message
                    guard message.status == .streaming else { return message }
                    // 只有推理、没来得及出正文的半截回复也要保留；
                    // 加载时标记为“已中断”，避免被当成完整回复（R3-10）。
                    if message.text.isEmpty, (message.reasoning ?? "").isEmpty { return nil }
                    message.status = .failed
                    return message
                }
            }
            conversations = decoded
            activeID = decoded.first?.id
            persist() // 旧格式顺手升级
        case .corrupt(let reason):
            do {
                _ = try StoreFile.recoverCorrupt(fileURL, label: "AIChatStore")
                conversations = []
                activeID = nil
                loadError = L10n.format("对话数据损坏（%@），原文件已备份；已从空列表开始。", reason)
            } catch {
                // 备份失败：保留原文件与当前内存状态，不 persist，避免覆盖唯一副本。
                writeBlocked = true
                loadError = L10n.format("对话数据损坏且无法备份（%@），未覆盖原文件；本次会话暂不保存。", error.localizedDescription)
                NSLog("AIChatStore load failed: code=\((error as NSError).code)")
            }
        case .unsupportedVersion(let version):
            // 更高版本写入的数据：只读拒绝，保留原文件，不 persist。
            writeBlocked = true
            loadError = L10n.format("对话数据由更高版本（schema v%@）写入，当前版本无法读取；已保留原文件。", String(version))
            NSLog("AIChatStore: unsupported schemaVersion \(version)")
        }
    }

    func persist() {
        guard !writeBlocked else { return }
        do {
            try StoreFile.save(conversations, to: fileURL)
        } catch {
            NSLog("AIChatStore persist failed: code=\((error as NSError).code)")
        }
    }

    func newConversation() {
        let conversation = Conversation(title: "新对话")
        conversations.insert(conversation, at: 0)
        trimToLimit()
        activeID = conversation.id
        persist()
    }

    func select(_ id: UUID) {
        activeID = id
    }

    func delete(_ id: UUID) {
        // C06-05：删除正在流式的会话前先取消任务，避免继续消耗 API 并阻塞新的发送。
        if streamingConversationID == id {
            cancelStreaming()
        }
        if streamFailure?.conversationID == id { streamFailure = nil }
        conversations.removeAll { $0.id == id }
        if conversations.isEmpty {
            newConversation()
            return
        }
        if activeID == id {
            activeID = conversations.first?.id
        }
        persist()
    }

    func conversation(_ id: UUID) -> Conversation? {
        conversations.first { $0.id == id }
    }

    func append(role: ChatMessage.Role, text: String, in conversationID: UUID) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = conversations.firstIndex(where: { $0.id == conversationID })
        else { return }

        conversations[index].messages.append(ChatMessage(role: role, text: trimmed))
        conversations[index].updatedAt = Date()
        if conversations[index].title == "新对话", role == .user {
            conversations[index].title = String(trimmed.prefix(18))
        }
        persist()
    }

    /// 流式回复：先插入占位消息，拿到 id 后逐段更新。
    @discardableResult
    func beginAssistantMessage(in conversationID: UUID) -> UUID? {
        guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return nil }
        let message = ChatMessage(role: .assistant, text: "", status: .streaming)
        conversations[index].messages.append(message)
        conversations[index].updatedAt = Date()
        lastStreamingPersistAt = Date.distantPast
        lastStreamingPersistedCharacters = 0
        persist()
        return message.id
    }

    /// 流式更新：text / reasoning 传 nil 表示该项不变（避免正文收尾时把推理清掉）。
    func updateMessage(in conversationID: UUID, id: UUID, text: String? = nil, reasoning: String? = nil) {
        guard let cIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIndex = conversations[cIndex].messages.firstIndex(where: { $0.id == id })
        else { return }
        if let text {
            conversations[cIndex].messages[mIndex].text = text
        }
        if let reasoning {
            conversations[cIndex].messages[mIndex].reasoning = reasoning
        }
        conversations[cIndex].updatedAt = Date()

        // R3-10：流式期间按时间 / 字符节流落盘，避免中途被杀整条丢失。
        let message = conversations[cIndex].messages[mIndex]
        let characters = message.text.count + (message.reasoning?.count ?? 0)
        let now = Date()
        if now.timeIntervalSince(lastStreamingPersistAt) >= Self.streamingPersistInterval
            || characters - lastStreamingPersistedCharacters >= Self.streamingPersistCharacters {
            lastStreamingPersistAt = now
            lastStreamingPersistedCharacters = characters
            persist()
        }
    }

    func finishMessage(in conversationID: UUID, id: UUID, status: ChatMessage.Status) {
        guard let cIndex = conversations.firstIndex(where: { $0.id == conversationID }),
              let mIndex = conversations[cIndex].messages.firstIndex(where: { $0.id == id })
        else { return }
        conversations[cIndex].messages[mIndex].status = status
        conversations[cIndex].updatedAt = Date()
    }

    func removeMessage(in conversationID: UUID, id: UUID) {
        guard let cIndex = conversations.firstIndex(where: { $0.id == conversationID }) else { return }
        conversations[cIndex].messages.removeAll { $0.id == id }
        persist()
    }

    func persistNow() {
        lastStreamingPersistAt = Date()
        lastStreamingPersistedCharacters = 0
        persist()
    }

    // MARK: - 流式任务取消 / 代次（C06-05 / C15-02）

    /// 登记一次新的流式任务并返回代次；旧任务的 `endStreaming(generation:)` 不会误清当前任务状态。
    @discardableResult
    func beginStreaming(in conversationID: UUID) -> Int {
        streamTask?.cancel()
        streamGeneration &+= 1
        streamFailure = nil
        streamingConversationID = conversationID
        return streamGeneration
    }

    /// 流式任务收尾：仅当代次仍是当前代次时才清理状态。
    func endStreaming(generation: Int) {
        guard generation == streamGeneration else { return }
        streamTask = nil
        streamingConversationID = nil
    }

    /// 给定代次是否仍是当前流式任务（旧任务在删除 / 导入 / 重新发送后应停止写入 store）。
    func isCurrentStream(_ generation: Int) -> Bool {
        generation == streamGeneration
    }

    /// 用户主动点“停止”：只取消底层任务、保留代次，让任务自身的 catch 收尾
    /// （保留已收文本并标记中断）。
    func stopStreaming() {
        streamTask?.cancel()
    }

    /// 取消当前流式任务并立即释放发送占位；旧任务后续回调 / defer 因代次失效而不再改动 store。
    func cancelStreaming() {
        streamGeneration &+= 1
        streamTask?.cancel()
        streamTask = nil
        streamingConversationID = nil
    }

    /// 取消当前流式任务并等待旧任务真正收尾（导入提交前使用）。
    @MainActor
    func cancelStreamingAndWait() async {
        guard let task = streamTask else {
            cancelStreaming()
            return
        }
        cancelStreaming()
        await task.value
    }

    /// 导入 / 整体替换：先取消流式任务，保留仍存在的原 activeID（否则退回第一条），再落盘（C15-02）。
    func replaceAll(with imported: [Conversation]) {
        cancelStreaming()
        streamFailure = nil
        let previousActive = activeID
        conversations = imported
        if let previousActive, imported.contains(where: { $0.id == previousActive }) {
            activeID = previousActive
        } else {
            activeID = imported.first?.id
        }
        persist()
    }

    private func trimToLimit() {
        guard conversations.count > Self.maxConversations else { return }
        // 按最近使用淘汰，避免删掉“最早创建但一直在用”的对话；当前会话优先保留
        let active = activeID
        let sorted = conversations.sorted { $0.updatedAt > $1.updatedAt }
        var kept = Array(sorted.prefix(Self.maxConversations))
        if let active,
           !kept.contains(where: { $0.id == active }),
           let current = conversations.first(where: { $0.id == active }) {
            kept[kept.count - 1] = current
        }
        conversations = kept
    }
}

// MARK: - 发送历史裁剪（R3-12）

/// 按粗略 token 预算裁剪历史：reasoning 计入预算，纯 reasoning 消息不整条丢弃。
/// 纯函数，便于自检 / 单测（`estimatedTokens` / `payloads`）。
enum AIChatHistory {
    /// 粗略 token 估算：CJK / 全角字符约 1 字 1 token，其它字符约 4 字符 1 token。
    static func estimatedTokens(_ text: String) -> Int {
        guard !text.isEmpty else { return 0 }
        var cjk = 0
        var other = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x2E80...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF,
                 0xFE30...0xFE4F, 0xFF00...0xFFEF, 0x20000...0x2FA1F:
                cjk += 1
            default:
                other += 1
            }
        }
        return cjk + (other + 3) / 4
    }

    /// 实际发送给模型的正文：纯 reasoning 消息用 reasoning 兜底，避免整条被跳过。
    static func payloadContent(for message: ChatMessage) -> String {
        if !message.text.isEmpty { return message.text }
        return message.reasoning ?? ""
    }

    /// 从最新消息向前按 token 预算保留；最新一条即使超预算也保留，避免丢掉当前问题。
    static func payloads(from messages: [ChatMessage], maxTokens: Int) -> [AIMessagePayload] {
        let budget = max(maxTokens, 1)
        var kept: [ChatMessage] = []
        var total = 0
        for message in messages.reversed() {
            let content = payloadContent(for: message)
            guard !content.isEmpty else { continue }
            let tokens = estimatedTokens(message.text) + estimatedTokens(message.reasoning ?? "")
            if total + tokens > budget, !kept.isEmpty { break }
            total += tokens
            kept.append(message)
        }
        var payloads = kept.reversed().map {
            AIMessagePayload(role: $0.role.rawValue, content: payloadContent(for: $0))
        }
        let included = Set(kept.map(\.id))
        let omitted = messages.contains { !payloadContent(for: $0).isEmpty && !included.contains($0.id) }
        if omitted {
            payloads.insert(
                AIMessagePayload(role: "system", content: "较早的对话已省略以控制上下文长度。"),
                at: 0
            )
        }
        return payloads
    }
}

// MARK: - AI 对话界面

final class AIConfigChangeTracker: ObservableObject {
    @Published var revision = 0
    private var observer: NSObjectProtocol?

    init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.aiConfigChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.revision += 1
        }
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}

struct AIChatView: View {
    let theme: ThemeTokens
    @ObservedObject private var store: AIChatStore

    @State private var input = ""
    @State private var errorText: String?
    @State private var showSettings = false
    @State private var confirmDelete = false
    @StateObject private var configTracker = AIConfigChangeTracker()

    @State private var baseURL = ""
    @State private var model = ""
    @State private var apiKeyInput = ""
    @State private var reasoningLevel = "high"
    @State private var webSearchEnabled = false
    @State private var providerID = "deepseek"
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false

    /// 是否跟随流式滚动：用户向上滚动后暂停，点「回到底部」或滚回底部后恢复。
    @State private var isFollowingBottom = true

    @FocusState private var inputFocused: Bool

    private static let chatScrollSpace = "aiChatScroll"

    init(theme: ThemeTokens, store: AIChatStore = .shared) {
        self.theme = theme
        _store = ObservedObject(wrappedValue: store)
    }

    private var isSending: Bool { store.streamingConversationID != nil }

    private let aiTint = Color(hex: 0x8B5CF6)

    var body: some View {
        VStack(spacing: 0) {
            header

            if showSettings {
                settingsForm
            } else {
                statusLine
                if let loadError = store.loadError {
                    errorBanner(loadError)
                }
                messages
                if let errorText {
                    errorBanner(errorText)
                } else if let failure = store.retryableFailure {
                    errorBanner(failure.message, retry: failure)
                }
                inputBar
            }
        }
        .onAppear {
            reloadSettings()
        }
        .onReceive(configTracker.$revision) { _ in
            if !showSettings {
                reloadSettings()
            }
        }
    }

    private func reloadSettings() {
        baseURL = AIConfig.baseURL
        model = AIConfig.model
        reasoningLevel = AIConfig.reasoning
        webSearchEnabled = AIConfig.webSearch && AIConfig.isDeepSeek
        providerID = AIConfig.providerID
    }

    /// 对话标题：用户/模型生成的内容原样显示；仅有内置默认标题参与本地化。
    private func displayConversationTitle(_ title: String?) -> String {
        guard let title, !title.isEmpty else { return L10n.t("对话") }
        return title == "新对话" ? L10n.t(title) : title
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 8) {
            PillButton(title: "新对话", theme: theme, systemImage: "plus", help: "开始一段新对话") {
                store.newConversation()
            }

            Menu {
                ForEach(store.conversations) { conversation in
                    Button {
                        store.select(conversation.id)
                    } label: {
                        Text(verbatim: displayConversationTitle(conversation.title))
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: displayConversationTitle(store.active?.title))
                        .font(.system(size: 10.5, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .semibold))
                        .foregroundStyle(theme.tertiaryText)
                }
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(maxWidth: 120, alignment: .leading)

            Spacer(minLength: 4)

            Text("\(store.conversations.count)/\(AIChatStore.maxConversations)")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.tertiaryText)

            IconActionButton(
                symbol: showSettings ? "xmark" : "gearshape",
                theme: theme,
                active: showSettings,
                size: 24,
                help: showSettings ? "返回对话" : "API 设置"
            ) {
                showSettings.toggle()
            }

            if !showSettings {
                IconActionButton(symbol: "trash", theme: theme, size: 24, help: "删除当前对话") {
                    confirmDelete = true
                }
                .disabled(isSending)
                .confirmationDialog(
                    "删除当前对话？此操作不可撤销。",
                    isPresented: $confirmDelete,
                    titleVisibility: .visible
                ) {
                    Button("删除", role: .destructive) {
                        if let id = store.activeID {
                            store.delete(id)
                        }
                    }
                    Button("取消", role: .cancel) {}
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 5)
    }

    // MARK: 状态

    private var statusLine: some View {
        HStack(spacing: 6) {
            if AIConfig.hasAPIKey || AIConfig.isLocalEndpoint {
                StatusDot(color: theme.accent)
                Text(AIConfig.model)
                    .foregroundStyle(theme.tertiaryText)
                    .lineLimit(1)

                Spacer(minLength: 4)

                reasoningMenu

                Image(systemName: "globe")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(AIConfig.webSearch ? theme.accent : theme.tertiaryText)
                    .help(L10n.t(AIConfig.webSearch ? "联网搜索已开启" : "未联网"))
            } else {
                StatusDot(color: Color(hex: 0xF59E0B))
                Text("未配置 API Key · 点右上角齿轮填写")
                    .foregroundStyle(Color(hex: 0xE08A00))
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 9.5, design: theme.fontDesign))
        .lineLimit(1)
        .padding(.horizontal, 16)
        .padding(.bottom, 5)
    }

    /// 对话内快速切换推理等级，立即写入配置。
    private var reasoningMenu: some View {
        Menu {
            ForEach(AIConfig.reasoningOptions, id: \.value) { option in
                Button {
                    reasoningLevel = option.value
                    AIConfig.reasoning = option.value
                    // P2-07：写完配置后递增版本并通知主设置页刷新 / 检测冲突。
                    AIConfig.commitConfigChange()
                } label: {
                    if reasoningLevel == option.value {
                        Label(L10n.format("推理 %@（当前）", L10n.translate(option.label)), systemImage: "checkmark")
                    } else {
                        Text(L10n.format("推理 %@", L10n.translate(option.label)))
                    }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(L10n.format("推理 %@", L10n.translate(AIConfig.reasoningLabel(reasoningLevel))))
                    .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                Image(systemName: "chevron.down")
                    .font(.system(size: 6.5, weight: .semibold))
            }
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(theme.chipBackground))
            .overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.5))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("切换推理等级")
    }

    // MARK: 设置

    private var settingsForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "API 设置", theme: theme, systemImage: "gearshape")

                HStack(spacing: 6) {
                    ForEach(AIConfig.providers) { provider in
                        providerChip(provider)
                    }
                    Spacer(minLength: 0)
                }

                settingsField("API 地址", text: $baseURL, placeholder: "https://api.deepseek.com")
                settingsField("模型", text: $model, placeholder: "deepseek-flash")

                VStack(alignment: .leading, spacing: 5) {
                    Text("推理等级")
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                    Picker("", selection: $reasoningLevel) {
                        ForEach(AIConfig.reasoningOptions, id: \.value) { option in
                            Text(option.label).tag(option.value)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .disabled(!AIConfig.isDeepSeekHost(baseURL))
                }

                Toggle(isOn: $webSearchEnabled) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("联网搜索")
                            .font(.system(size: 11, weight: .medium, design: theme.fontDesign))
                            .foregroundStyle(theme.primaryText)
                        Text("每条消息先检索网页（仅 DeepSeek 地址支持），建议搭配「低」推理等级")
                            .font(.system(size: 9, design: theme.fontDesign))
                            .foregroundStyle(theme.tertiaryText)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!AIConfig.isDeepSeekHost(baseURL))

                SecureField("API Key（留空表示不修改）", text: $apiKeyInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(theme.fieldFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                    )

                HStack(spacing: 6) {
                    if testing {
                        ProgressView().controlSize(.mini)
                    }
                    Text(testResult ?? testPlaceholder)
                        .font(.system(size: 9, design: theme.fontDesign))
                        .foregroundStyle(testResult == nil ? theme.tertiaryText : (testOK ? theme.accent : Color(hex: 0xD7263D)))
                        .lineLimit(2)
                }

                Text("Key 只存 Keychain，不写入配置文件；只有点击发送或「测试连接」时才会发出请求（测试会联网查询 /models 校验模型，不发送聊天内容）。")
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    PillButton(title: "保存", theme: theme, prominent: true) { saveSettings() }
                    PillButton(title: "测试连接", theme: theme, enabled: !testing) { testConnection() }
                    PillButton(title: "取消", theme: theme) {
                        reloadSettings()
                        showSettings = false
                    }
                    Spacer(minLength: 0)
                    Button("清空 Key") {
                        if AIConfig.clearAPIKey() {
                            testResult = "已清空 Key"
                        } else {
                            testResult = "清空 Key 失败：Keychain 拒绝删除，请解锁钥匙串后重试。"
                        }
                        testOK = false
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                }
            }
            .padding(12)
            .cardSurface(theme, interactive: false)
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.never)
    }

    private var testPlaceholder: String {
        AIConfig.hasAPIKey ? "保存前可先测试连接" : "尚未配置 Key"
    }

    private func providerChip(_ provider: AIProviderPreset) -> some View {
        let selected = providerID == provider.id
        return Button {
            // 只改草稿，不写全局配置；点“保存”才提交，点“取消”自动回滚
            providerID = provider.id
            baseURL = provider.baseURL
            model = provider.model
            if provider.id != "deepseek" {
                webSearchEnabled = false
            }
            testResult = nil
        } label: {
            Text(provider.name)
                .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(selected ? Color.white : theme.secondaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(selected ? AnyShapeStyle(theme.accentFill) : AnyShapeStyle(theme.chipBackground))
                )
        }
        .buttonStyle(.plain)
        .help(L10n.t(provider.note))
    }

    private func settingsField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(theme.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(theme.cardBorder, lineWidth: 0.5)
                )
        }
    }

    @discardableResult
    private func applySettings() -> Bool {
        guard let normalized = AIConfig.normalizedBaseURL(baseURL) else {
            errorText = "API 地址无效：需要 http(s) 地址；非本机服务必须使用 https。"
            return false
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            errorText = "请填写模型名。"
            return false
        }
        let isDeepSeekAddress = AIConfig.isDeepSeekHost(normalized)
        if !isDeepSeekAddress {
            webSearchEnabled = false
        }
        // 先写 Key 再提交其它字段：Key 失败时整次保存不生效，避免半提交
        if !apiKeyInput.isEmpty {
            guard AIConfig.saveAPIKey(apiKeyInput) else {
                errorText = "保存 API Key 失败（Keychain 拒绝写入），请解锁钥匙串后重试。"
                return false
            }
            apiKeyInput = ""
        }

        AIConfig.baseURL = normalized
        AIConfig.model = trimmedModel
        baseURL = normalized
        model = trimmedModel
        AIConfig.reasoning = reasoningLevel
        AIConfig.webSearch = isDeepSeekAddress ? webSearchEnabled : false
        AIConfig.providerID = AIConfig.detectedProviderID
        providerID = AIConfig.providerID
        // P2-07：所有字段写完后递增配置版本并广播 aiConfigChanged。
        AIConfig.commitConfigChange()
        return true
    }

    private func saveSettings() {
        guard applySettings() else { return }
        errorText = nil
        showSettings = false
    }

    private func testConnection() {
        guard !testing else { return }
        // 只用草稿值测试，绝不写入全局配置；「保存」才落盘
        guard let normalized = AIConfig.normalizedBaseURL(baseURL) else {
            errorText = "API 地址无效：需要 http(s)；非本机服务必须使用 https"
            return
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            errorText = "请填写模型名"
            return
        }
        let draftKey = apiKeyInput.isEmpty ? AIConfig.apiKey : apiKeyInput
        testing = true
        testResult = "正在测试…"
        testOK = false

        Task { @MainActor in
            let result = await AIService.testConnection(
                baseURL: normalized,
                model: trimmedModel,
                apiKey: draftKey
            )
            testing = false
            switch result {
            case .ok(let message):
                testResult = message
                testOK = true
            case .failure(let message):
                testResult = message
                testOK = false
            }
        }
    }

    // MARK: 消息

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(store.active?.messages ?? []) { message in
                        if message.role == .user {
                            userBubble(message)
                                .id(message.id)
                        } else {
                            AssistantBubble(
                                message: message,
                                theme: theme,
                                tint: aiTint,
                                onRegenerate: message.id == regenerableAssistantID ? regenerate : nil
                            )
                            .id(message.id)
                        }
                    }
                    if isSending, store.streamingConversationID == store.activeID, store.active?.messages.last?.role != .assistant {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("正在请求模型…")
                                .font(.system(size: 9.5, design: theme.fontDesign))
                                .foregroundStyle(theme.tertiaryText)
                            Spacer()
                        }
                        .padding(.horizontal, 4)
                    }
                    if (store.active?.messages.isEmpty ?? true), !isSending {
                        emptyMessages
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("bottom")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    // AppKit 层观察真实滚动位置：SwiftUI 的 preference 不会随 NSScrollView 滚动刷新
                    ChatScrollProbe { nearBottom, didScroll in
                        handleScrollProbe(nearBottom: nearBottom, didScroll: didScroll)
                    }
                )
            }
            .scrollIndicators(.never)
            .frame(maxHeight: .infinity)
            .onAppear {
                followToBottom(proxy)
            }
            .onChange(of: store.activeID) { _, _ in
                // 切换对话：直接定位到底部并恢复跟随
                isFollowingBottom = true
                followToBottom(proxy)
            }
            .onChange(of: store.active?.messages.count ?? 0) { _, _ in
                // 自己刚发出的消息：强制回到底部并恢复跟随；其它增删沿用当前状态
                if store.active?.messages.last?.role == .user {
                    isFollowingBottom = true
                }
                if isFollowingBottom {
                    followToBottom(proxy)
                }
            }
            .onChange(of: store.active?.messages.last?.text) { _, _ in
                if isFollowingBottom {
                    scrollToBottom(proxy, animated: false)
                }
            }
            .onChange(of: store.active?.messages.last?.reasoning) { _, _ in
                if isFollowingBottom {
                    scrollToBottom(proxy, animated: false)
                }
            }
            .onChange(of: isSending) { _, _ in
                if isFollowingBottom {
                    scrollToBottom(proxy, animated: false)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if !isFollowingBottom {
                    backToBottomButton(proxy)
                }
            }
        }
    }

    /// 只有“滚动 / 视口变化”才改变跟随状态；流式内容增长由 onChange 负责滚动，
    /// 不能因为内容变高瞬间离底就误判成用户上滑。
    private func handleScrollProbe(nearBottom: Bool, didScroll: Bool) {
        guard didScroll else { return }
        if nearBottom != isFollowingBottom {
            isFollowingBottom = nearBottom
        }
    }

    private func backToBottomButton(_ proxy: ScrollViewProxy) -> some View {
        Button {
            isFollowingBottom = true
            followToBottom(proxy)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 8.5, weight: .bold))
                Text("回到底部")
                    .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
            }
            .foregroundStyle(theme.secondaryText)
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Capsule().fill(theme.chipBackground))
            .overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.5))
            .shadow(color: theme.cardShadow, radius: 4, x: 0, y: 2)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 14)
        .padding(.bottom, 8)
        .help("已暂停自动跟随，点击回到底部")
    }

    private var emptyMessages: some View {
        VStack(spacing: 7) {
            IconTile(symbol: "sparkles", tint: aiTint, theme: theme, size: 38)
                .padding(.bottom, 2)
            Text("开始一段新对话")
                .font(.system(size: 12, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            Text("支持 Markdown / 代码块；手动发送，不会自动请求。")
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }

    /// 先滚一次，再等一次布局完成补滚：长对话首帧内容高度可能还没算完。
    private func followToBottom(_ proxy: ScrollViewProxy) {
        scrollToBottom(proxy, animated: false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            guard isFollowingBottom else { return }
            scrollToBottom(proxy, animated: false)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool = true) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            } else {
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private func userBubble(_ message: ChatMessage) -> some View {
        HStack(alignment: .bottom, spacing: 6) {
            Spacer(minLength: 34)
            Text(verbatim: message.text)
                .font(.system(size: 11.5, design: theme.fontDesign))
                .foregroundStyle(Color.white)
                .lineSpacing(2)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(theme.accentFill)
                )
                .shadow(color: theme.accentShadow.opacity(0.55), radius: 4, x: 0, y: 2)
                .textSelection(.enabled)
        }
    }

    private func errorBanner(_ text: String, retry failure: AIChatStore.StreamFailure? = nil) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9.5, design: theme.fontDesign))
                .lineLimit(2)
            Spacer(minLength: 0)
            if let failure {
                Button("重试") {
                    guard store.prepareRetry(failure) else { return }
                    startStreaming(in: failure.conversationID)
                }
                .buttonStyle(.plain)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(theme.accent)
            }
        }
        .foregroundStyle(Color(hex: 0xD7263D))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private var inputBar: some View {
        HStack(spacing: 7) {
            let webSearchAvailable = AIConfig.isDeepSeek
            IconActionButton(
                symbol: "globe",
                theme: theme,
                active: webSearchEnabled && webSearchAvailable,
                size: 28,
                help: !webSearchAvailable
                    ? "仅 DeepSeek 官方地址支持联网搜索"
                    : (webSearchEnabled ? "联网搜索已开启：每条消息先检索网页" : "开启联网搜索")
            ) {
                // P2-08：非 DeepSeek 地址下不允许写入联网开关。
                guard webSearchAvailable else { return }
                webSearchEnabled.toggle()
                AIConfig.webSearch = webSearchEnabled
                // P2-07：写完配置后通知主设置页刷新 / 检测冲突。
                AIConfig.commitConfigChange()
            }
            .disabled(!webSearchAvailable)
            .opacity(webSearchAvailable ? 1 : 0.4)

            TextField("输入消息…", text: $input, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
                .lineLimit(1...3)
                .focused($inputFocused)
                .onSubmit(send)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(theme.fieldFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(inputFocused ? theme.accent.opacity(0.5) : theme.cardBorder, lineWidth: inputFocused ? 1 : 0.5)
                )
                .animation(.easeOut(duration: 0.15), value: inputFocused)

            if isSending {
                if store.streamingConversationID == store.activeID {
                    PillButton(title: "停止", theme: theme, systemImage: "stop.fill", help: "停止生成") {
                        stopStreaming()
                    }
                } else {
                    PillButton(
                        title: "生成中",
                        theme: theme,
                        systemImage: "hourglass",
                        enabled: false,
                        help: "另一个会话正在生成"
                    ) {}
                }
            } else {
                PillButton(
                    title: "发送",
                    theme: theme,
                    prominent: true,
                    enabled: !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    send()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    // MARK: 发送 / 流式

    private func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              !isSending,
              let conversationID = store.activeID
        else { return }
        store.append(role: .user, text: text, in: conversationID)
        input = ""
        errorText = nil
        startStreaming(in: conversationID)
    }

    /// 重新生成由用户显式点击，与失败横幅的重试分开处理。
    private var regenerableAssistantID: UUID? {
        guard !isSending,
              let messages = store.active?.messages,
              let last = messages.last,
              last.role == .assistant,
              messages.dropLast().last?.role == .user
        else { return nil }
        return last.id
    }

    private func regenerate() {
        guard let id = store.activeID, let answerID = regenerableAssistantID else { return }
        store.removeMessage(in: id, id: answerID)
        startStreaming(in: id)
    }

    private func stopStreaming() {
        // 只取消底层任务、保留代次：让任务自身 catch 保留已收文本并标记为“已中断”。
        store.stopStreaming()
    }

    private func startStreaming(in conversationID: UUID) {
        guard store.streamingConversationID == nil,
              let question = store.conversation(conversationID)?.messages.last, question.role == .user else { return }
        errorText = nil

        // P2-08：发送前再次约束，只有 DeepSeek 官方地址才能进入联网搜索阶段。
        let useWebSearch = AIConfig.webSearch && AIConfig.isDeepSeek
        let generation = store.beginStreaming(in: conversationID)

        store.streamTask = Task { @MainActor in
            defer { store.endStreaming(generation: generation) }

            var sources: [WebSearchResult] = []
            var searchContext: String?

            if useWebSearch {
                guard let key = AIConfig.apiKey, !key.isEmpty else {
                    if store.isCurrentStream(generation) {
                        store.recordFailure(in: conversationID, questionID: question.id, partialID: nil,
                                            message: "联网搜索需要 API Key，请先到设置里填写。")
                    }
                    return
                }
                do {
                    let query = question.text
                    sources = try await WebSearchService.search(
                        query,
                        apiKey: key,
                        baseURL: AIConfig.baseURL
                    )
                    // 搜索期间被删除 / 导入 / 新任务取代：不再继续。
                    guard store.isCurrentStream(generation) else { return }
                    if !sources.isEmpty {
                        // C06-06：带“不可信外部数据”声明的结构化上下文；C06-02：受统一预算约束。
                        searchContext = WebSearchService.contextMessage(for: query, results: sources)
                    }
                } catch {
                    guard store.isCurrentStream(generation) else { return }
                    // R3-11：用户主动停止 / 会话被删除导致的取消，不写“联网搜索失败”。
                    if isCancellation(error) || Task.isCancelled { return }
                    store.recordFailure(in: conversationID, questionID: question.id, partialID: nil,
                                        message: L10n.format("联网搜索失败：%@", error.localizedDescription))
                    return
                }
            }

            guard store.isCurrentStream(generation) else { return }

            // C06-02：网页资料与历史共用同一 token 预算——先为搜索上下文留额度，再裁剪历史。
            let searchTokens = searchContext.map { AIChatHistory.estimatedTokens($0) } ?? 0
            let historyBudget = max(AIConfig.historyTokenBudget - searchTokens, 1)
            var history = trimmedHistory(for: conversationID, maxTokens: historyBudget)
            if let searchContext {
                history.insert(AIMessagePayload(role: "system", content: searchContext), at: 0)
            }

            guard let assistantID = store.beginAssistantMessage(in: conversationID) else {
                return
            }

            var accumulated = ""
            var accumulatedReasoning = ""
            do {
                var lastFlush = Date.distantPast
                _ = try await AIService.streamChat(history) { contentDelta, reasoningDelta in
                    // 被删除 / 导入 / 新任务取代后，旧任务的回调不再写入 store（C06-05 / C15-02）。
                    guard store.isCurrentStream(generation) else { return }
                    if !contentDelta.isEmpty { accumulated += contentDelta }
                    if !reasoningDelta.isEmpty { accumulatedReasoning += reasoningDelta }
                    let now = Date()
                    guard now.timeIntervalSince(lastFlush) >= 0.06 else { return }
                    lastFlush = now
                    store.updateMessage(
                        in: conversationID,
                        id: assistantID,
                        text: accumulated,
                        reasoning: accumulatedReasoning.isEmpty ? nil : accumulatedReasoning
                    )
                }
                guard store.isCurrentStream(generation) else { return }

                // 结束时补齐最后一次，避免节流漏掉尾部内容
                store.updateMessage(
                    in: conversationID,
                    id: assistantID,
                    text: accumulated,
                    reasoning: accumulatedReasoning.isEmpty ? nil : accumulatedReasoning
                )

                if !sources.isEmpty {
                    let footer = sources.enumerated()
                        .map { "\n\($0.offset + 1). \($0.element.title) — \($0.element.url)" }
                        .joined(separator: "\n")
                    accumulated += L10n.t("\n\n---\n**参考来源**\n") + footer
                    store.updateMessage(in: conversationID, id: assistantID, text: accumulated)
                }

                store.finishMessage(in: conversationID, id: assistantID, status: .completed)
                store.persistNow()
            } catch {
                // 会话已被删除 / 替换：旧任务不再改动（可能已被清理的）消息与错误横幅。
                guard store.isCurrentStream(generation) else { return }
                // 先把已收到的正文/推理落库，再决定是删除还是标记中断
                store.updateMessage(
                    in: conversationID,
                    id: assistantID,
                    text: accumulated,
                    reasoning: accumulatedReasoning.isEmpty ? nil : accumulatedReasoning
                )
                if accumulated.isEmpty, accumulatedReasoning.isEmpty {
                    store.removeMessage(in: conversationID, id: assistantID)
                } else {
                    store.finishMessage(in: conversationID, id: assistantID, status: .failed)
                }
                if !isCancellation(error) && !Task.isCancelled {
                    let partial = accumulated.isEmpty && accumulatedReasoning.isEmpty ? nil : assistantID
                    store.recordFailure(in: conversationID, questionID: question.id, partialID: partial,
                                        message: error.localizedDescription)
                }
                store.persistNow()
            }
        }
    }

    /// 按粗略 token 预算从最新消息向前保留，防止长对话把上下文撑爆（R3-12）。
    private func trimmedHistory(
        for conversationID: UUID,
        maxTokens: Int = AIConfig.historyTokenBudget
    ) -> [AIMessagePayload] {
        let messages = store.conversation(conversationID)?.messages ?? []
        return AIChatHistory.payloads(from: messages, maxTokens: maxTokens)
    }

    private func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        let ns = error as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }
}

// MARK: - 滚动位置测量

/// 直接观察 SwiftUI ScrollView 底层的 NSScrollView：
/// SwiftUI 的 GeometryReader/preference 在 AppKit 滚动时不会刷新，
/// 只有 NSScrollView 的 bounds/frame 通知能实时反映滚动位置。
private final class ChatScrollProbeView: NSView {
    /// (是否贴近底部, 是否为滚动/视口变化)
    var onReport: ((Bool, Bool) -> Void)?

    private let nearBottomThreshold: CGFloat = 30
    private weak var observedScrollView: NSScrollView?
    private var attachRetries = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        attach()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            detach()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func attach() {
        guard let scrollView = enclosingScrollView else {
            // NSViewRepresentable 的视图可能比 NSScrollView 晚一步进入层级；最多重试几次
            guard attachRetries < 10 else { return }
            attachRetries += 1
            DispatchQueue.main.async { [weak self] in
                guard let self, self.window != nil else { return }
                self.attach()
            }
            return
        }
        attachRetries = 0
        guard scrollView !== observedScrollView else { return }
        detach()
        observedScrollView = scrollView

        let center = NotificationCenter.default
        let clipView = scrollView.contentView
        clipView.postsBoundsChangedNotifications = true
        clipView.postsFrameChangedNotifications = true
        center.addObserver(
            self,
            selector: #selector(handleViewportChange(_:)),
            name: NSView.boundsDidChangeNotification,
            object: clipView
        )
        center.addObserver(
            self,
            selector: #selector(handleViewportChange(_:)),
            name: NSView.frameDidChangeNotification,
            object: clipView
        )
        if let documentView = scrollView.documentView {
            documentView.postsFrameChangedNotifications = true
            center.addObserver(
                self,
                selector: #selector(handleContentChange(_:)),
                name: NSView.frameDidChangeNotification,
                object: documentView
            )
        }
        DispatchQueue.main.async { [weak self] in
            self?.evaluate(didScroll: false)
        }
    }

    private func detach() {
        NotificationCenter.default.removeObserver(self)
        observedScrollView = nil
    }

    @objc private func handleViewportChange(_ notification: Notification) {
        evaluate(didScroll: true)
    }

    @objc private func handleContentChange(_ notification: Notification) {
        evaluate(didScroll: false)
    }

    private func evaluate(didScroll: Bool) {
        guard let scrollView = observedScrollView ?? enclosingScrollView,
              let documentView = scrollView.documentView
        else { return }
        let clipView = scrollView.contentView
        let viewportHeight = clipView.bounds.height
        let contentHeight = documentView.frame.height
        guard viewportHeight > 1 else { return }

        let distanceToBottom = contentHeight - (clipView.bounds.origin.y + viewportHeight)
        let nearBottom = distanceToBottom <= nearBottomThreshold || contentHeight <= viewportHeight + 1
        onReport?(nearBottom, didScroll)
    }
}

private struct ChatScrollProbe: NSViewRepresentable {
    let onReport: (Bool, Bool) -> Void

    func makeNSView(context: Context) -> ChatScrollProbeView {
        let view = ChatScrollProbeView()
        view.onReport = onReport
        return view
    }

    func updateNSView(_ nsView: ChatScrollProbeView, context: Context) {
        nsView.onReport = onReport
    }
}

// MARK: - 助手气泡（Markdown）

private struct AssistantBubble: View {
    let message: ChatMessage
    let theme: ThemeTokens
    let tint: Color
    var onRegenerate: (() -> Void)?

    @State private var hovering = false
    @State private var copied = false
    /// 推理区域默认折叠：流式时显示「思考中…」，结束后显示「已思考（点击展开）」。
    @State private var reasoningExpanded = false

    private var reasoningText: String { message.reasoning ?? "" }
    private var hasReasoning: Bool { !reasoningText.isEmpty }
    private var isThinking: Bool { message.status == .streaming && message.text.isEmpty }

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            IconTile(symbol: "sparkles", tint: tint, theme: theme, size: 20)

            VStack(alignment: .leading, spacing: 5) {
                if hasReasoning {
                    reasoningSection
                }
                answerSection
                if hovering, hasHoverActions {
                    hoverActions
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .padding(.top, 1)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: 300, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(theme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
            )
            .onHover { hovering = $0 }
            .shadow(color: theme.cardShadow, radius: 4, x: 0, y: 2)

            Spacer(minLength: 32)
        }
    }

    // MARK: 推理（思考过程）区域

    private var reasoningSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    reasoningExpanded.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    if isThinking {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "brain.head.profile")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    Text(reasoningTitle)
                        .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 7, weight: .bold))
                        .rotationEffect(.degrees(reasoningExpanded ? 90 : 0))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(theme.secondaryText)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L10n.t(reasoningExpanded ? "收起思考过程" : "展开思考过程"))

            if reasoningExpanded {
                Text(verbatim: reasoningText)
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineSpacing(1.5)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(theme.chipBackground.opacity(0.5))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(theme.cardBorder, lineWidth: 0.5)
        )
    }

    private var reasoningTitle: String {
        if isThinking { return "思考中…" }
        return reasoningExpanded ? "已思考（点击收起）" : "已思考（点击展开）"
    }

    // MARK: 正文区域

    @ViewBuilder
    private var answerSection: some View {
        if !message.text.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                MarkdownView(
                    text: message.text,
                    theme: theme,
                    fontSize: 11.5,
                    isStreaming: message.status == .streaming
                )
                if message.status == .failed {
                    Text("已中断")
                        .font(.system(size: 9, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }
            }
        } else if hasReasoning {
            // 推理和正文分开：只有思考过程时也不留空白，给出明确状态
            if message.status == .streaming {
                // 「思考中…」已由上方推理区域表达，这里不再重复
                EmptyView()
            } else if message.status == .failed {
                Text("已中断")
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
            } else {
                Text("（没有返回正文）")
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
            }
        } else {
            HStack(spacing: 5) {
                if message.status == .streaming {
                    ProgressView().controlSize(.mini)
                    Text("正在生成…")
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                } else if message.status == .failed {
                    Text("生成失败")
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                } else {
                    Text("（空回复）")
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }
            }
        }
    }

    // MARK: 悬浮操作

    private var hasHoverActions: Bool {
        onRegenerate != nil || !message.text.isEmpty
    }

    /// 操作行放在正文下方，不再用 overlay 盖住回答文字。
    @ViewBuilder
    private var hoverActions: some View {
        HStack(spacing: 4) {
            if let onRegenerate {
                Button(action: onRegenerate) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 8, weight: .semibold))
                        Text("重新生成")
                            .font(.system(size: 8.5, weight: .medium))
                    }
                    .foregroundStyle(theme.secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(theme.chipBackground))
                    .overlay(Capsule().strokeBorder(theme.cardBorder, lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .help("删除这条回复并重新生成")
            }
            if !message.text.isEmpty {
                Button(action: copy) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(copied ? theme.accent : theme.secondaryText)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(theme.chipBackground))
                }
                .buttonStyle(.plain)
                .help("复制整段回复")
            }
        }
    }

    private func copy() {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(message.text, forType: .string)
        withAnimation(.easeOut(duration: 0.15)) { copied = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation(.easeOut(duration: 0.2)) { copied = false }
        }
    }
}
