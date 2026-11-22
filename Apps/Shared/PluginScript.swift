import CoreFoundation
import Foundation

/// 插件的文本处理指令。用 JSON 数组描述，在宿主内安全执行，不加载任何代码。
struct PluginOp: Codable, Hashable {
    let op: String
    var from: String?
    var to: String?
    var path: String?
    var separator: String?
    var index: Int?
    var length: Int?
    var value: String?
}

enum PluginScriptError: Error {
    case unknownOp(String)
    case invalidJSON
    case missingPath
}

enum PluginScript {
    /// 按顺序把 ops 应用到 input；任一步失败返回 nil。
    static func apply(_ input: String, ops: [PluginOp]) -> String? {
        var current = input
        for op in ops {
            guard let next = applyOne(current, op) else { return nil }
            current = next
        }
        return current
    }

    private static func applyOne(_ input: String, _ op: PluginOp) -> String? {
        switch op.op {
        case "trim":
            return input.trimmingCharacters(in: .whitespacesAndNewlines)
        case "uppercase":
            return input.uppercased()
        case "lowercase":
            return input.lowercased()
        case "prepend":
            return (op.value ?? "") + input
        case "append":
            return input + (op.value ?? "")
        case "replace":
            let from = op.from ?? ""
            guard !from.isEmpty else { return input }
            return input.replacingOccurrences(of: from, with: op.to ?? "")
        case "regex_replace":
            guard let from = op.from, let to = op.to,
                  let regex = try? NSRegularExpression(pattern: from) else { return nil }
            let range = NSRange(input.startIndex..., in: input)
            return regex.stringByReplacingMatches(in: input, range: range, withTemplate: to)
        case "slice":
            let chars = Array(input)
            let start = min(max(op.index ?? 0, 0), chars.count)
            guard start < chars.count else { return "" }
            let requested = op.length ?? (chars.count - start)
            let safeLength = min(max(requested, 0), chars.count - start)
            return String(chars[start..<(start + safeLength)])
        case "split_take":
            let separator = op.separator ?? "\n"
            guard !separator.isEmpty else { return input }
            let parts = input.components(separatedBy: separator)
            let index = op.index ?? 0
            guard index >= 0 && index < parts.count else { return "" }
            return parts[index]
        case "json_pretty":
            guard let data = input.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let pretty = try? JSONSerialization.data(
                      withJSONObject: object,
                      options: [.prettyPrinted, .sortedKeys]
                  ) else { return nil }
            return String(data: pretty, encoding: .utf8)
        case "json_get":
            return jsonGet(input, path: op.path ?? op.value ?? "")
        case "base64_encode":
            return Data(input.utf8).base64EncodedString()
        case "base64_decode":
            guard let data = Data(base64Encoded: input) else { return nil }
            return String(data: data, encoding: .utf8)
        case "url_encode":
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
            return input.addingPercentEncoding(withAllowedCharacters: allowed)
        case "url_decode":
            return input.removingPercentEncoding
        default:
            return nil
        }
    }

    /// 支持 `data.items[0].title` 这样的路径。
    static func jsonGet(_ input: String, path: String) -> String? {
        guard let data = input.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) else {
            return nil
        }
        var current: Any = root
        for rawComponent in path.split(separator: ".") {
            var component = String(rawComponent)
            var index: Int?
            if component.hasSuffix("]"), let open = component.firstIndex(of: "[") {
                let indexText = component[component.index(after: open)..<component.index(before: component.endIndex)]
                index = Int(indexText)
                component = String(component[..<open])
            }
            if !component.isEmpty {
                guard let dict = current as? [String: Any],
                      let next = dict[component] else { return nil }
                current = next
            }
            if let index {
                guard let array = current as? [Any], index >= 0, index < array.count else { return nil }
                current = array[index]
            }
        }
        switch current {
        case let string as String: return string
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            return number.stringValue
        default:
            if let data = try? JSONSerialization.data(withJSONObject: current),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
            return nil
        }
    }
}
