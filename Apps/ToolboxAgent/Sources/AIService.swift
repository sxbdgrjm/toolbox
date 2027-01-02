import Foundation

// MARK: - 网络会话（C18-01）

/// 统一的 AI 网络会话：显式请求 / 资源超时，避免流式 bytes 或普通 data 遇到半开连接无限挂起。
/// 使用 ephemeral 配置（不落缓存、不带 Cookie）；URLSession 的 async API 会随 Task 取消而中止请求。
enum AIHTTPSession {
    /// 流式 / 非流式对话：无数据间隔 90 秒超时，单次请求总时长 10 分钟上限。
    static let chat = make(requestTimeout: 90, resourceTimeout: 600)
    /// 连接测试（GET /models）。
    static let connectionTest = make(requestTimeout: 15, resourceTimeout: 30)
    /// 联网搜索（POST /v1/tools/search）。
    static let webSearch = make(requestTimeout: 30, resourceTimeout: 60)

    static func make(requestTimeout: TimeInterval, resourceTimeout: TimeInterval) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = resourceTimeout
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }
}

// MARK: - 有上限的普通 HTTP 响应（C06-01）

enum AIHTTPError: Error {
    case notHTTP
    case tooLarge
}

struct AIHTTPResponse {
    let data: Data
    let http: HTTPURLResponse
}

enum AIHTTP {
    /// 有上限地读取普通（非流式）响应：边收边计数，超限立即停止（C26-07：不再先写满临时文件再判断）。
    /// 非 200 响应只保留前 4KB 用于错误提示。网络错误以 URLError 抛出。
    static func loadBounded(_ request: URLRequest, session: URLSession, limit: Int, trace: DiagnosticTrace? = nil) async throws -> AIHTTPResponse {
        let (bytes, response) = try await session.bytes(for: request)
        guard let http = response as? HTTPURLResponse else { throw AIHTTPError.notHTTP }
        trace?.http = http.statusCode
        let isSuccess = http.statusCode == 200
        let cap = isSuccess ? limit : 4096
        if let length = http.value(forHTTPHeaderField: "Content-Length").flatMap({ Int64($0) }),
           length > Int64(cap), isSuccess {
            throw AIHTTPError.tooLarge
        }
        var data = Data()
        data.reserveCapacity(min(cap, 64 * 1024))
        do {
            for try await byte in bytes {
                if data.count >= cap {
                    if isSuccess { throw AIHTTPError.tooLarge }
                    break
                }
                data.append(byte)
            }
        } catch let error as AIHTTPError {
            throw error
        }
        return AIHTTPResponse(data: data, http: http)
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
    case responseTooLarge
    case outputTooLong
    case incompleteStream

    var errorDescription: String? {
        switch self {
        case .missingKey:
            return L10n.t("还没有配置 API Key，点右上角齿轮填写。")
        case .invalidURL:
            return L10n.t("API 地址无效，请检查设置。")
        case .badResponse:
            return L10n.t("服务端返回异常，请稍后重试。")
        case .http(let code, let message):
            return L10n.format("请求失败（HTTP %@）：%@", String(code), message)
        case .emptyReply:
            return L10n.t("模型没有返回内容。")
        case .responseTooLarge:
            return L10n.t("服务端返回内容过大，已中止接收。")
        case .incompleteStream:
            return L10n.t("回复中途结束，已保留收到的内容。")
        case .outputTooLong:
            return L10n.t("模型回复过长，已停止接收（已保留已生成内容）。")
        }
    }
}

enum AIConnectionResult {
    case ok(String)
    case failure(String)
}

enum AIService {
    // MARK: 响应上限（C06-01）

    /// 非流式 chat 响应上限（1 MB）。
    static let maxNonStreamResponseBytes = 1 * 1024 * 1024
    /// `/models` 响应上限（2 MB）。
    static let maxModelsResponseBytes = 2 * 1024 * 1024
    /// 流式原始响应总字节上限（4 MB）。
    static let maxStreamResponseBytes = 4 * 1024 * 1024
    /// 单条 SSE 事件（一行）上限（64 KB）。
    static let maxStreamLineBytes = 64 * 1024
    /// 累计正文 / 推理字符上限：超限停止接收，已收到的内容保留。
    static let maxStreamOutputCharacters = 200_000
    static let maxStreamReasoningCharacters = 200_000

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
                /// 推理模型（DeepSeek-R1 等）的思考过程增量
                let reasoningContent: String?

                enum CodingKeys: String, CodingKey {
                    case content
                    case reasoningContent = "reasoning_content"
                }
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
        guard let base = AIConfig.normalizedBaseURL(AIConfig.baseURL),
              let url = URL(string: base + suffix)
        else {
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
        let trace = AppLog.trace(.chat)
        defer { trace?.finish() }
        do {
            let value = try await performChat(messages, trace: trace)
            trace?.success = true
            return value
        } catch {
            trace?.record(error)
            throw error
        }
    }

    private static func performChat(_ messages: [AIMessagePayload], trace: DiagnosticTrace?) async throws -> String {
        let url = try endpoint("/chat/completions")
        let request = try makeRequest(url: url, stream: false, messages: messages)

        let response: AIHTTPResponse
        do {
            response = try await AIHTTP.loadBounded(
                request,
                session: AIHTTPSession.chat,
                limit: maxNonStreamResponseBytes, trace: trace
            )
        } catch AIHTTPError.tooLarge {
            throw AIError.responseTooLarge
        } catch AIHTTPError.notHTTP {
            throw AIError.badResponse
        }
        let http = response.http
        guard http.statusCode == 200 else {
            let text = String(data: response.data, encoding: .utf8) ?? ""
            throw AIError.http(http.statusCode, String(text.prefix(200)))
        }

        let decoded = try JSONDecoder().decode(ResponseBody.self, from: response.data)
        guard let content = decoded.choices.first?.message.content, !content.isEmpty else {
            throw AIError.emptyReply
        }
        return content
    }

    // MARK: 流式

    /// 部分兼容服务只发送 finish_reason，另一些只发送 [DONE]。普通 EOF 不能证明回答已完成。
    struct StreamProgress {
        private(set) var sawDone = false
        private var sawFinish = false

        mutating func consume(_ line: String) -> (String, String)? {
            guard line.hasPrefix("data:") else { return nil }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { sawDone = true; return nil }
            guard let choice = (try? JSONDecoder().decode(StreamChunk.self, from: Data(payload.utf8)))?.choices.first
            else { return nil }
            if let reason = choice.finishReason, !reason.isEmpty { sawFinish = true }
            guard let delta = choice.delta else { return nil }
            return (delta.content ?? "", delta.reasoningContent ?? "")
        }

        func validateEnd() throws {
            guard sawDone || sawFinish else { throw AIError.incompleteStream }
        }
    }

    /// 逐 token 回调：(正文增量, 推理增量)；返回完整正文。
    /// 推理模型可能只返回 reasoning_content，此时返回空字符串（不抛 emptyReply）。
    /// 取消任务即可中止请求；单条事件、总字节、累计正文 / 推理长度均有上限（C06-01）。
    static func streamChat(
        _ messages: [AIMessagePayload],
        onDelta: @escaping @MainActor (String, String) -> Void
    ) async throws -> String {
        let trace = AppLog.trace(.stream)
        defer { trace?.finish() }
        do {
            let value = try await performStreamChat(messages, onDelta: onDelta, trace: trace)
            trace?.success = true
            return value
        } catch {
            trace?.record(error)
            throw error
        }
    }

    private static func performStreamChat(
        _ messages: [AIMessagePayload],
        onDelta: @escaping @MainActor (String, String) -> Void,
        trace: DiagnosticTrace?
    ) async throws -> String {
        let url = try endpoint("/chat/completions")
        let request = try makeRequest(url: url, stream: true, messages: messages)

        let (bytes, response) = try await AIHTTPSession.chat.bytes(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AIError.badResponse
        }
        trace?.http = http.statusCode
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
        var fullReasoning = ""
        var lineBuffer: [UInt8] = []
        lineBuffer.reserveCapacity(4096)
        var totalBytes = 0
        var progress = StreamProgress()

        func handleLine(_ line: String) async throws {
            guard let (contentDelta, reasoningDelta) = progress.consume(line) else { return }
            guard !contentDelta.isEmpty || !reasoningDelta.isEmpty else { return }

            // 超限：不再追加、不再回调；已收到的正文 / 推理由界面保留。
            guard full.count + contentDelta.count <= maxStreamOutputCharacters,
                  fullReasoning.count + reasoningDelta.count <= maxStreamReasoningCharacters
            else { throw AIError.outputTooLong }

            full += contentDelta
            fullReasoning += reasoningDelta
            await MainActor.run { onDelta(contentDelta, reasoningDelta) }
        }

        // 自己按行缓冲（不用 bytes.lines）：单行长度可提前限制，避免一条超大事件先占满内存。
        for try await byte in bytes {
            try Task.checkCancellation()
            totalBytes += 1
            guard totalBytes <= maxStreamResponseBytes else { throw AIError.responseTooLarge }
            if byte == 0x0A { // \n
                if lineBuffer.last == 0x0D { lineBuffer.removeLast() } // 兼容 \r\n
                let line = String(decoding: lineBuffer, as: UTF8.self)
                lineBuffer.removeAll(keepingCapacity: true)
                try await handleLine(line)
                if progress.sawDone { break }
            } else {
                guard lineBuffer.count < maxStreamLineBytes else { throw AIError.responseTooLarge }
                lineBuffer.append(byte)
            }
        }

        // 最后一行可能没有换行结尾。
        if !progress.sawDone, !lineBuffer.isEmpty {
            if lineBuffer.last == 0x0D { lineBuffer.removeLast() }
            let line = String(decoding: lineBuffer, as: UTF8.self)
            try await handleLine(line)
        }

        // 只有思考过程、没有正文时不算失败，交给界面展示推理内容
        try Task.checkCancellation()
        guard !full.isEmpty || !fullReasoning.isEmpty else { throw AIError.emptyReply }
        try progress.validateEnd()
        return full
    }

    // MARK: 连接测试

    /// 用草稿参数测试连接，全程不读写全局 AIConfig（「测试连接」不应保存配置）。
    ///
    /// 只 GET `/models` 校验所选模型是否在服务端列表中：不再回退到 chat ping，
    /// 因此不会发送聊天内容、不会产生聊天计费（C06-04）。该请求会联网，由用户显式点击触发。
    static func testConnection(
        baseURL: String,
        model: String,
        apiKey: String?
    ) async -> AIConnectionResult {
        guard let base = AIConfig.normalizedBaseURL(baseURL) else {
            return .failure(L10n.t("API 地址无效：需要 http(s)；非本机服务必须使用 https"))
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            return .failure(L10n.t("请填写模型名"))
        }
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let host = URL(string: base)?.host?.lowercased() ?? ""
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host == "::1"
        if key.isEmpty, !isLocal {
            return .failure(L10n.t("未配置 API Key"))
        }

        guard let url = URL(string: base + "/models") else {
            return .failure(L10n.t("API 地址无效"))
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }

        let trace = AppLog.trace(.connection)
        defer { trace?.finish() }
        let response: AIHTTPResponse
        do {
            response = try await AIHTTP.loadBounded(
                request,
                session: AIHTTPSession.connectionTest,
                limit: maxModelsResponseBytes, trace: trace
            )
        } catch AIHTTPError.tooLarge {
            return .failure(L10n.t("模型列表响应过大，无法验证连接"))
        } catch {
            trace?.record(error)
            return .failure(L10n.t("无法连接，请检查地址与网络"))
        }

        let http = response.http
        if http.statusCode == 401 || http.statusCode == 403 {
            return .failure(L10n.format("Key 无效或没有权限（HTTP %@）", String(http.statusCode)))
        }
        guard http.statusCode == 200 else {
            if http.statusCode == 404 || http.statusCode == 405 {
                return .failure(L10n.format("该服务不支持 GET /models（HTTP %@），无法验证连接", String(http.statusCode)))
            }
            let text = String(data: response.data, encoding: .utf8) ?? ""
            let detail = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let suffix = detail.isEmpty ? "" : (L10n.effectiveLanguage == .en ? " — " : "：") + String(detail.prefix(120))
            return .failure(L10n.format("连接失败（HTTP %@）%@", String(http.statusCode), suffix))
        }

        guard let decoded = try? JSONDecoder().decode(ModelsResponse.self, from: response.data) else {
            return .failure(L10n.t("服务返回的模型列表无法解析，无法验证连接"))
        }
        guard !decoded.data.isEmpty else {
            return .failure(L10n.format("服务返回的模型列表为空，无法确认模型「%@」存在", trimmedModel))
        }

        // 校验所选模型确实存在于服务端列表（兼容 "models/xxx" 前缀写法与大小写）。
        let target = trimmedModel.lowercased()
        let matched = decoded.data.contains { item in
            let id = item.id.lowercased()
            return id == target || id.hasSuffix("/" + target)
        }
        guard matched else {
            let names = L10n.list(decoded.data.prefix(5).map(\.id))
            let more = decoded.data.count > 5 ? L10n.t(" 等") : ""
            return .failure(L10n.format("连接成功，但模型列表中没有「%@」。可用模型：%@%@", trimmedModel, names, more))
        }

        trace?.success = true
        return .ok(L10n.format("连接成功 · 模型「%@」可用（共 %@ 个模型）", trimmedModel, String(decoded.data.count)))
    }
}
