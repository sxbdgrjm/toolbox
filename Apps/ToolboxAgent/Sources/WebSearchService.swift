import Foundation

struct WebSearchResult: Codable, Hashable {
    let title: String
    let url: String
    let snippet: String?
    let summary: String?
    let content: String?
}

enum WebSearchError: LocalizedError {
    case unsupportedProvider
    case missingKey
    case badURL
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .unsupportedProvider:
            return "当前 API 地址不支持联网搜索（仅 DeepSeek 官方地址支持 Search）。"
        case .missingKey:
            return "联网搜索需要 API Key。"
        case .badURL:
            return "搜索接口地址无效。"
        case .http(let code, let message):
            return "搜索失败（HTTP \(code)）：\(message)"
        }
    }
}

/// DeepSeek Search：POST /v1/tools/search
enum WebSearchService {
    private struct RequestBody: Encodable {
        let query: String
        let count: Int
        let need_content: Bool
        let ori_question: String
    }

    private struct ResponseBody: Decodable {
        let results: [WebSearchResult]
    }

    /// 兼容用户填写带 /v1 的 baseURL：先归一化到站点根路径，再拼 /v1/tools/search。
    static func searchURLString(baseURL: String) -> String? {
        guard let base = AIConfig.normalizedBaseURL(baseURL),
              var components = URLComponents(string: base)
        else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.hasSuffix("/v1") { path.removeLast(3) }
        components.path = path + "/v1/tools/search"
        return components.url?.absoluteString
    }

    static func search(
        _ query: String,
        apiKey: String,
        baseURL: String,
        count: Int = 5
    ) async throws -> [WebSearchResult] {
        guard AIConfig.isDeepSeek else {
            throw WebSearchError.unsupportedProvider
        }
        guard !apiKey.isEmpty else {
            throw WebSearchError.missingKey
        }

        guard let urlString = searchURLString(baseURL: baseURL),
              let url = URL(string: urlString)
        else {
            throw WebSearchError.badURL
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            RequestBody(query: query, count: count, need_content: true, ori_question: query)
        )

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw WebSearchError.badURL
        }
        guard http.statusCode == 200 else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw WebSearchError.http(http.statusCode, String(text.prefix(200)))
        }

        let decoded = try JSONDecoder().decode(ResponseBody.self, from: data)
        return decoded.results
    }
}
