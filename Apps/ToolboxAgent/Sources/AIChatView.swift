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

    static let shared = AIChatStore()

    @Published var conversations: [Conversation] = []
    @Published var activeID: UUID?
    /// 流式任务归属 store，而不是视图；收起面板/切模块不中断。
    @Published var streamingConversationID: UUID?
    var streamTask: Task<Void, Never>?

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
    }

    var active: Conversation? {
        conversations.first { $0.id == activeID }
    }

    func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard var decoded = StoreFile.load([Conversation].self, from: fileURL) else {
            StoreFile.recoverCorrupt(fileURL, label: "AIChatStore")
            conversations = []
            activeID = nil
            return
        }
        for index in decoded.indices {
            decoded[index].messages = decoded[index].messages.compactMap { message in
                var message = message
                guard message.status == .streaming else { return message }
                // 只有推理、没来得及出正文的半截回复也要保留
                if message.text.isEmpty, (message.reasoning ?? "").isEmpty { return nil }
                message.status = .completed
                return message
            }
        }
        conversations = decoded
        activeID = decoded.first?.id
        persist() // 旧格式顺手升级
    }

    func persist() {
        do {
            try StoreFile.save(conversations, to: fileURL)
        } catch {
            NSLog("AIChatStore persist failed: \(error)")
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
    @State private var lastPrompt: String?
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
                messages
                if let errorText {
                    errorBanner(errorText)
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
        webSearchEnabled = AIConfig.webSearch
        providerID = AIConfig.providerID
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
                        Text(conversation.title)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(store.active?.title ?? "对话")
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
                    .help(AIConfig.webSearch ? "联网搜索已开启" : "未联网")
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

                Text("Key 只存 Keychain，不写入配置文件；只有点击发送时才会发出请求。")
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
                        AIConfig.clearAPIKey()
                        testResult = "已清空 Key"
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
        .help(provider.note)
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
            Text(message.text)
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

    private func errorBanner(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
            Text(text)
                .font(.system(size: 9.5, design: theme.fontDesign))
                .lineLimit(2)
            Spacer(minLength: 0)
            if lastPrompt != nil {
                Button("重试") {
                    retry()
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
            IconActionButton(
                symbol: "globe",
                theme: theme,
                active: webSearchEnabled,
                size: 28,
                help: webSearchEnabled ? "联网搜索已开启：每条消息先检索网页" : "开启联网搜索"
            ) {
                webSearchEnabled.toggle()
                AIConfig.webSearch = webSearchEnabled
            }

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

    private func retry() {
        guard !isSending, let conversationID = store.activeID else { return }
        errorText = nil
        // 丢掉上一轮的半截回复，重新生成
        if let last = store.conversation(conversationID)?.messages.last, last.role == .assistant {
            store.removeMessage(in: conversationID, id: last.id)
        }
        startStreaming(in: conversationID)
    }

    /// 最后一条 assistant 回复可重新生成：删掉它并重发上一条 user 内容（复用 retry 逻辑）。
    private var regenerableAssistantID: UUID? {
        guard !isSending,
              let messages = store.active?.messages,
              let last = messages.last,
              last.role == .assistant,
              messages.contains(where: { $0.role == .user })
        else { return nil }
        return last.id
    }

    private func regenerate() {
        guard regenerableAssistantID != nil else { return }
        retry()
    }

    private func stopStreaming() {
        store.streamTask?.cancel()
    }

    private func startStreaming(in conversationID: UUID) {
        guard store.streamingConversationID == nil else { return }
        errorText = nil
        store.streamingConversationID = conversationID
        lastPrompt = store.conversation(conversationID)?
            .messages
            .last(where: { $0.role == .user })?
            .text

        let useWebSearch = AIConfig.webSearch
        var history = trimmedHistory(for: conversationID)

        store.streamTask?.cancel()
        store.streamTask = Task { @MainActor in
            defer {
                store.streamingConversationID = nil
                store.streamTask = nil
            }

            var sources: [WebSearchResult] = []

            if useWebSearch {
                guard let key = AIConfig.apiKey, !key.isEmpty else {
                    errorText = "联网搜索需要 API Key，请先到设置里填写。"
                    return
                }
                do {
                    let query = lastPrompt ?? ""
                    sources = try await WebSearchService.search(
                        query,
                        apiKey: key,
                        baseURL: AIConfig.baseURL
                    )
                    if !sources.isEmpty {
                        let context = sources.enumerated().map { index, result in
                            let body = result.summary ?? result.snippet ?? result.content ?? ""
                            return "[\(index + 1)] \(result.title)\n\(body)\nURL: \(result.url)"
                        }.joined(separator: "\n\n")
                        history.insert(
                            AIMessagePayload(
                                role: "system",
                                content: "你已联网检索到以下网页资料。请优先依据这些资料回答，并在引用处用 [1][2] 标注来源；资料不足时明确说明。\n\n\(context)"
                            ),
                            at: 0
                        )
                    }
                } catch {
                    errorText = "联网搜索失败：\(error.localizedDescription)"
                    return
                }
            }

            guard let assistantID = store.beginAssistantMessage(in: conversationID) else {
                return
            }

            var accumulated = ""
            var accumulatedReasoning = ""
            do {
                var lastFlush = Date.distantPast
                _ = try await AIService.streamChat(history) { contentDelta, reasoningDelta in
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
                    accumulated += "\n\n---\n**参考来源**\n" + footer
                    store.updateMessage(in: conversationID, id: assistantID, text: accumulated)
                }

                store.finishMessage(in: conversationID, id: assistantID, status: .completed)
                store.persistNow()
            } catch {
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
                if !isCancellation(error) {
                    errorText = error.localizedDescription
                }
                store.persistNow()
            }
        }
    }

    /// 按字符预算从最新消息向前保留，防止长对话把上下文撑爆。
    private func trimmedHistory(
        for conversationID: UUID,
        maxCharacters: Int = 24_000
    ) -> [AIMessagePayload] {
        let messages = store.conversation(conversationID)?.messages ?? []
        var kept: [ChatMessage] = []
        var total = 0
        for message in messages.reversed() {
            guard !message.text.isEmpty else { continue }
            total += message.text.count
            if total > maxCharacters, !kept.isEmpty { break }
            kept.append(message)
        }
        var payloads = kept.reversed().map { message in
            AIMessagePayload(role: message.role.rawValue, content: message.text)
        }
        if kept.count < messages.filter({ !$0.text.isEmpty }).count {
            payloads.insert(
                AIMessagePayload(role: "system", content: "较早的对话已省略以控制上下文长度。"),
                at: 0
            )
        }
        return payloads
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
            .help(reasoningExpanded ? "收起思考过程" : "展开思考过程")

            if reasoningExpanded {
                Text(reasoningText)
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
                MarkdownView(text: message.text, theme: theme, fontSize: 11.5)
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
