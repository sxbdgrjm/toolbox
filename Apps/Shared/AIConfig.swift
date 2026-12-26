import Foundation

// MARK: - 配置

struct AIProviderPreset: Identifiable, Hashable {
    let id: String
    let name: String
    let baseURL: String
    let model: String
    let note: String
    let requiresKey: Bool
}

enum AIConfig {
    private static let sharedDefaults = UserDefaults(suiteName: SharedKeys.suiteName)
    /// 自检/单测可临时注入独立 suite（见 `withDefaults`），正常路径为 nil。
    private static var defaultsOverride: UserDefaults?
    private static var defaults: UserDefaults? {
        defaultsOverride ?? sharedDefaults
    }

    private static let baseURLKey = "ai.baseURL"
    private static let modelKey = "ai.model"
    private static let reasoningKey = "ai.reasoning"
    private static let providerKey = "ai.provider"
    private static let keyAccount = "apiKey"

    /// 自检/单测 seam：在指定 defaults suite 下同步执行 body，结束后恢复原 suite 与 Key 存在性缓存，
    /// 避免读写真实共享 defaults 污染其他进程（C13-03）。
    static func withDefaults<T>(suiteName: String, _ body: () throws -> T) rethrows -> T {
        let previousDefaults = defaultsOverride
        let previousCache = cachedKeyPresence
        defaultsOverride = UserDefaults(suiteName: suiteName)
        cachedKeyPresence = nil
        defer {
            defaultsOverride = previousDefaults
            cachedKeyPresence = previousCache
        }
        return try body()
    }

    static let providers: [AIProviderPreset] = [
        AIProviderPreset(
            id: "deepseek", name: "DeepSeek",
            baseURL: "https://api.deepseek.com", model: "deepseek-flash",
            note: "推理等级 / 联网搜索原生支持", requiresKey: true
        ),
        AIProviderPreset(
            id: "openai", name: "OpenAI",
            baseURL: "https://api.openai.com/v1", model: "gpt-4o-mini",
            note: "OpenAI 兼容接口", requiresKey: true
        ),
        AIProviderPreset(
            id: "ollama", name: "Ollama",
            baseURL: "http://localhost:11434/v1", model: "llama3.2",
            note: "本机模型，无需 Key", requiresKey: false
        ),
        AIProviderPreset(
            id: "custom", name: "自定义",
            baseURL: "", model: "",
            note: "任意 OpenAI 兼容服务", requiresKey: true
        ),
    ]

    static var providerID: String {
        get { defaults?.string(forKey: providerKey) ?? "deepseek" }
        set { defaults?.set(newValue, forKey: providerKey) }
    }

    static var currentProvider: AIProviderPreset {
        providers.first { $0.id == providerID } ?? providers[0]
    }

    static func applyProvider(_ provider: AIProviderPreset) {
        providerID = provider.id
        // 切换到“自定义”时清空，避免还悄悄指向上一家的地址/模型
        baseURL = provider.baseURL
        model = provider.model
        if provider.id != "deepseek" {
            webSearch = false
        }
    }

    static var baseURL: String {
        get { defaults?.string(forKey: baseURLKey) ?? "https://api.deepseek.com" }
        set {
            defaults?.set(newValue, forKey: baseURLKey)
            cachedKeyPresence = nil
            // 非 DeepSeek 地址不支持联网搜索：切换地址后立即清掉旧开关，避免残留不受支持的状态。
            if !isDeepSeekHost(newValue) {
                defaults?.set(false, forKey: webSearchKey)
            }
        }
    }

    /// 写入前统一校验/归一化；失败返回 false，不会改动旧地址。
    @discardableResult
    static func setBaseURL(_ raw: String) -> Bool {
        guard let normalized = normalizedBaseURL(raw) else { return false }
        baseURL = normalized
        return true
    }

    /// 从给定地址推导服务商（纯函数，不读写 defaults；便于自检/单测）。
    static func detectedProviderID(forBaseURL raw: String) -> String {
        // 用 host 判断，兼容 /v1、大小写、尾斜杠
        if isDeepSeekHost(raw) { return "deepseek" }
        guard let host = URL(string: normalizedBaseURL(raw) ?? "")?.host?.lowercased() else {
            return "custom"
        }
        if host == "api.openai.com" { return "openai" }
        if isLocalHost(host) { return "ollama" }
        return "custom"
    }

    /// 从当前地址推导服务商，避免用户改了地址但 provider 仍停在旧值。
    static var detectedProviderID: String {
        detectedProviderID(forBaseURL: baseURL)
    }

    /// 跨进程配置变更后清 Key 存在性缓存。
    static func invalidateKeyPresenceCache() {
        cachedKeyPresence = nil
    }

    static var model: String {
        get { defaults?.string(forKey: modelKey) ?? "deepseek-flash" }
        set { defaults?.set(newValue, forKey: modelKey) }
    }

    /// off / low / high / max（DeepSeek 的推理等级；off 用 thinking.disabled 表达）
    static var reasoning: String {
        get { defaults?.string(forKey: reasoningKey) ?? "high" }
        set { defaults?.set(newValue, forKey: reasoningKey) }
    }

    private static let webSearchKey = "ai.webSearch"

    static var webSearch: Bool {
        get { (defaults?.object(forKey: webSearchKey) as? Bool ?? false) && isDeepSeek }
        set {
            // 仅 DeepSeek 官方地址支持联网搜索；非 DeepSeek 时永不接受 true（P2-08）。
            defaults?.set(newValue && isDeepSeek, forKey: webSearchKey)
        }
    }

    static func isDeepSeekHost(_ raw: String) -> Bool {
        guard let host = URL(string: normalizedBaseURL(raw) ?? "")?.host?.lowercased() else {
            return false
        }
        // 严格 host 白名单：避免 evil-deepseek.com 之类的地址被当成官方
        return host == "api.deepseek.com" || host.hasSuffix(".deepseek.com")
    }

    static var isDeepSeek: Bool {
        isDeepSeekHost(baseURL)
    }

    /// 校验并规范化 API 地址：必须 http(s)；非本机强制 https。返回 nil 表示无效。
    static func normalizedBaseURL(_ raw: String) -> String? {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        value = value.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if !value.lowercased().hasPrefix("http://"), !value.lowercased().hasPrefix("https://") {
            let hostPart = value.split(separator: "/").first.map(String.init) ?? value
            let lowerHost = hostPart.lowercased()
            let isLocalHost = lowerHost.hasPrefix("localhost")
                || lowerHost.hasPrefix("127.0.0.1")
                || lowerHost.hasPrefix("0.0.0.0")
                || lowerHost.hasPrefix("[::1]")
            value = (isLocalHost ? "http://" : "https://") + value
        }
        guard let url = URL(string: value), let host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host == "::1"
        if value.lowercased().hasPrefix("http://"), !isLocal {
            return nil
        }
        return value
    }

    /// 本地服务（Ollama 等）允许不填 Key。
    static var isLocalEndpoint: Bool {
        guard let host = URL(string: normalizedBaseURL(baseURL) ?? "")?.host?.lowercased() else {
            return false
        }
        return isLocalHost(host)
    }

    private static func isLocalHost(_ host: String) -> Bool {
        host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host == "::1"
    }

    static var requiresKey: Bool {
        currentProvider.requiresKey && !isLocalEndpoint
    }

    static let reasoningOptions: [(value: String, label: String)] = [
        ("off", "关闭"),
        ("low", "低"),
        ("high", "高"),
        ("max", "极高"),
    ]

    static func reasoningLabel(_ value: String) -> String {
        reasoningOptions.first { $0.value == value }?.label ?? value
    }

    static var apiKey: String? {
        Keychain.get(account: keyAccount)
    }

    private static let historyTokenBudgetKey = "ai.historyTokenBudget"

    /// 发送历史消息的粗略 token 预算（默认 8000）。可在 defaults 写入 `ai.historyTokenBudget`
    /// 覆盖，用于适配不同上下文窗口的模型（R3-12）。
    static var historyTokenBudget: Int {
        if let stored = defaults?.object(forKey: historyTokenBudgetKey) as? Int, stored > 0 {
            return stored
        }
        return 8_000
    }

    private static let configRevisionKey = "ai.configRevision"

    /// 配置版本号：每次 AI 配置保存 / 快捷切换后递增，供主设置页做冲突检测（P2-07）。
    static var configRevision: Int {
        get { defaults?.integer(forKey: configRevisionKey) ?? 0 }
        set { defaults?.set(max(0, newValue), forKey: configRevisionKey) }
    }

    /// 写完所有 AIConfig 字段后调用：递增版本并广播 `aiConfigChanged`，
    /// 让主设置页 / 其他进程刷新或检测冲突（P2-07）。
    static func commitConfigChange() {
        configRevision += 1
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.aiConfigChangedNotification),
            object: nil
        )
    }

    private static var cachedKeyPresence: Bool?

    /// body 高频求值时只读缓存；保存/清空 Key、改地址时失效。
    static var hasAPIKey: Bool {
        if let cachedKeyPresence {
            return cachedKeyPresence
        }
        if isLocalEndpoint {
            cachedKeyPresence = true
            return true
        }
        // 优先用默认值里的存在标记，避免每次打开面板都读 Keychain（ad-hoc 重签会弹 ACL）
        if defaults?.object(forKey: SharedKeys.aiHasKey) != nil {
            let stored = defaults?.bool(forKey: SharedKeys.aiHasKey) ?? false
            cachedKeyPresence = stored
            return stored
        }
        let value = !(apiKey ?? "").isEmpty
        cachedKeyPresence = value
        if value {
            defaults?.set(true, forKey: SharedKeys.aiHasKey)
        }
        return value
    }

    @discardableResult
    static func saveAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ok = Keychain.set(trimmed, account: keyAccount)
        guard ok else { return false }
        cachedKeyPresence = true
        defaults?.set(true, forKey: SharedKeys.aiHasKey)
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.aiKeySavedNotification),
            object: nil
        )
        return true
    }

    /// 清除 Key。只有 Keychain 确认删除成功（或本就无条目）才更新状态并广播；
    /// 删除失败时保留真实状态并返回 false（P2-12）。
    @discardableResult
    static func clearAPIKey() -> Bool {
        guard Keychain.delete(account: keyAccount) else { return false }
        cachedKeyPresence = false
        defaults?.set(false, forKey: SharedKeys.aiHasKey)
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.aiKeySavedNotification),
            object: nil
        )
        return true
    }
}
