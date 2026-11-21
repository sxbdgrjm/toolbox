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
    private static let defaults = UserDefaults(suiteName: SharedKeys.suiteName)
    private static let baseURLKey = "ai.baseURL"
    private static let modelKey = "ai.model"
    private static let reasoningKey = "ai.reasoning"
    private static let providerKey = "ai.provider"
    private static let keyAccount = "apiKey"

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
    }

    static var baseURL: String {
        get { defaults?.string(forKey: baseURLKey) ?? "https://api.deepseek.com" }
        set { defaults?.set(newValue, forKey: baseURLKey) }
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
        get { defaults?.object(forKey: webSearchKey) as? Bool ?? false }
        set { defaults?.set(newValue, forKey: webSearchKey) }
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
            value = "https://" + value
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
        return host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host == "::1"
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

    static var hasAPIKey: Bool {
        !(apiKey ?? "").isEmpty || isLocalEndpoint
    }

    @discardableResult
    static func saveAPIKey(_ key: String) -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ok = Keychain.set(trimmed, account: keyAccount)
        guard ok else { return false }
        defaults?.set(true, forKey: SharedKeys.aiHasKey)
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.aiKeySavedNotification),
            object: nil
        )
        return true
    }

    static func clearAPIKey() {
        Keychain.delete(account: keyAccount)
        defaults?.set(false, forKey: SharedKeys.aiHasKey)
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.aiKeySavedNotification),
            object: nil
        )
    }
}

// MARK: - 网络

struct AIMessagePayload: Codable {
    let role: String
    let content: String
}

enum AIError: LocalizedError {
    case missingKey
    case invalidURL
    case badResponse
    case http(Int, String)
    case emptyReply

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return "还没有配置 API Key，点右上角齿轮填写。"
        case .invalidURL:
            return "API 地址无效，请检查设置。"
        case .badResponse:
            return "服务端返回异常，请稍后重试。"
        case .http(let code, let message):
            return "请求失败（HTTP \(code)）：\(message)"
        case .emptyReply:
            return "模型没有返回内容。"
        }
    }
}

enum AIConnectionResult {
    case ok(String)
    case failure(String)
}

enum AIService {
    private struct RequestBody: Encodable {
        let model: String
        let messages: [AIMessagePayload]
        let stream: Bool
        let reasoningEffort: String?
        let thinking: Thinking?

        enum CodingKeys: String, CodingKey {
            case model
            case messages
            case stream
            case thinking
            case reasoningEffort = "reasoning_effort"
        }

        struct Thinking: Encodable {
            let type: String
        }
    }

    private struct ResponseBody: Decodable {
        struct Choice: Decodable {
            let message: AIMessagePayload
        }
        let choices: [Choice]
    }

    private struct StreamChunk: Decodable {
        struct Choice: Decodable {
            struct Delta: Decodable {
                let content: String?
            }
            let delta: Delta?
            let finishReason: String?

            enum CodingKeys: String, CodingKey {
                case delta
                case finishReason = "finish_reason"
            }
        }
        let choices: [Choice]
    }

    private struct ModelsResponse: Decodable {
        struct Model: Decodable {
            let id: String
        }
        let data: [Model]
    }

    // MARK: 请求构造

    private static func endpoint(_ suffix: String) throws -> URL {
        let base = AIConfig.baseURL
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty, let url = URL(string: base + suffix) else {
            throw AIError.invalidURL
        }
        return url
    }

    private static func makeRequest(url: URL, stream: Bool, messages: [AIMessagePayload]) throws -> URLRequest {
        let key = AIConfig.apiKey ?? ""
        guard !key.isEmpty || AIConfig.isLocalEndpoint else {
            throw AIError.missingKey
        }

        let isDeepSeek = AIConfig.isDeepSeek
        let level = AIConfig.reasoning
        let thinking: RequestBody.Thinking? = isDeepSeek
            ? RequestBody.Thinking(type: level == "off" ? "disabled" : "enabled")
            : nil
        // 非 DeepSeek（OpenAI 兼容）不一定接受 reasoning_effort，只在 DeepSeek 下发
        let effort: String? = isDeepSeek && level != "off" ? level : nil

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(
            RequestBody(
                model: AIConfig.model,
                messages: messages,
                stream: stream,
                reasoningEffort: effort,
                thinking: thinking
            )
        )
        return request
    }

    // MARK: 非流式

    static func chat(_ messages: [AIMessagePayload]) async throws -> String {
        let url = try endpoint("/chat/completions")
        let request = try makeRequest(url: url, stream: false, messages: messages)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIError.badResponse
        }
        guard http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw AIError.http(http.statusCode, String(text.prefix(200)))
        }

        let decoded = try JSONDecoder().decode(ResponseBody.self, from: data)
        guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
            throw AIError.emptyReply
        }
        return content
    }

    // MARK: 流式

    /// 逐 token 回调；返回完整文本。取消任务即可中止请求。
    static func streamChat(
        _ messages: [AIMessagePayload],
        onDelta: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        let url = try endpoint("/chat/completions")
        let request = try makeRequest(url: url, stream: true, messages: messages)

        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIError.badResponse
        }
        guard http.statusCode == 200 else {
            var body = Data()
            for try await byte in bytes {
                body.append(byte)
                if body.count > 4096 { break }
            }
            let text = String(data: body, encoding: .utf8) ?? ""
            throw AIError.http(http.statusCode, String(text.prefix(200)))
        }

        var full = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data),
                  let delta = chunk.choices.first?.delta?.content,
                  !delta.isEmpty
            else { continue }

            full += delta
            await MainActor.run { onDelta(delta) }
        }

        guard !full.isEmpty else { throw AIError.emptyReply }
        return full
    }

    // MARK: 连接测试

    static func testConnection() async -> AIConnectionResult {
        if AIConfig.requiresKey, !AIConfig.hasAPIKey {
            return .failure("未配置 API Key")
        }

        // 先试 /models（OpenAI 兼容服务大多支持）
        if let url = try? endpoint("/models") {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 15
            if let key = AIConfig.apiKey, !key.isEmpty {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse {
                if http.statusCode == 200 {
                    if let decoded = try? JSONDecoder().decode(ModelsResponse.self, from: data) {
                        return .ok("连接成功 · 可用模型 \(decoded.data.count) 个")
                    }
                    return .ok("连接成功")
                }
                if http.statusCode == 401 || http.statusCode == 403 {
                    return .failure("Key 无效或没有权限（HTTP \(http.statusCode)）")
                }
            }
        }

        // 回退：发一条最小消息验证 chat 接口
        do {
            _ = try await chat([AIMessagePayload(role: "user", content: "ping")])
            return .ok("连接成功（chat 接口可用）")
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}
