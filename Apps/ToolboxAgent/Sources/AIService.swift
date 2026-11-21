import Foundation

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

    /// 逐 token 回调：(正文增量, 推理增量)；返回完整正文。
    /// 推理模型可能只返回 reasoning_content，此时返回空字符串（不抛 emptyReply）。
    /// 取消任务即可中止请求。
    static func streamChat(
        _ messages: [AIMessagePayload],
        onDelta: @escaping @MainActor (String, String) -> Void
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
        var fullReasoning = ""
        for try await line in bytes.lines {
            try Task.checkCancellation()
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if payload == "[DONE]" { break }
            guard let data = payload.data(using: .utf8),
                  let chunk = try? JSONDecoder().decode(StreamChunk.self, from: data),
                  let delta = chunk.choices.first?.delta
            else { continue }

            let contentDelta = delta.content ?? ""
            let reasoningDelta = delta.reasoningContent ?? ""
            guard !contentDelta.isEmpty || !reasoningDelta.isEmpty else { continue }

            full += contentDelta
            fullReasoning += reasoningDelta
            await MainActor.run { onDelta(contentDelta, reasoningDelta) }
        }

        // 只有思考过程、没有正文时不算失败，交给界面展示推理内容
        guard !full.isEmpty || !fullReasoning.isEmpty else { throw AIError.emptyReply }
        return full
    }

    // MARK: 连接测试

    /// 用草稿参数测试连接，全程不读写全局 AIConfig（「测试连接」不应保存配置）。
    static func testConnection(
        baseURL: String,
        model: String,
        apiKey: String?
    ) async -> AIConnectionResult {
        guard let base = AIConfig.normalizedBaseURL(baseURL) else {
            return .failure("API 地址无效：需要 http(s)；非本机服务必须使用 https")
        }
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            return .failure("请填写模型名")
        }
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let host = URL(string: base)?.host?.lowercased() ?? ""
        let isLocal = host == "localhost" || host == "127.0.0.1" || host == "0.0.0.0" || host == "::1"
        if key.isEmpty, !isLocal {
            return .failure("未配置 API Key")
        }

        // 先试 /models（OpenAI 兼容服务大多支持）
        if let url = URL(string: base + "/models") {
            var request = URLRequest(url: url)
            request.httpMethod = "GET"
            request.timeoutInterval = 15
            if !key.isEmpty {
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
        guard let chatURL = URL(string: base + "/chat/completions") else {
            return .failure("API 地址无效")
        }
        var request = URLRequest(url: chatURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let payload: [String: Any] = [
            "model": trimmedModel,
            "messages": [["role": "user", "content": "ping"]],
            "stream": false,
        ]
        request.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else {
            return .failure("无法连接，请检查地址与网络")
        }
        if http.statusCode == 200 {
            return .ok("连接成功（chat 接口可用）")
        }
        let text = String(data: data, encoding: .utf8) ?? ""
        return .failure("连接失败（HTTP \(http.statusCode)）：\(String(text.prefix(120)))")
    }
}
