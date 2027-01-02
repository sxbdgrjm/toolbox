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

enum PluginScriptError: Error, LocalizedError {
    case unknownOp(String)
    case invalidJSON
    case missingPath
    case stepFailed(String)
    case tooManyOps(Int)
    case inputTooLong(Int)
    case outputTooLong
    case patternTooLong(Int)
    case invalidPattern(String)
    case regexTooComplex
    case regexTimedOut
    case regexBusy
    case scriptTimedOut

    var errorDescription: String? {
        switch self {
        case .unknownOp(let op):
            return L10n.format("不支持的处理指令：%@", op)
        case .invalidJSON:
            return L10n.t("不是合法 JSON")
        case .missingPath:
            return L10n.t("缺少 JSON 路径")
        case .stepFailed(let op):
            return L10n.format("处理指令执行失败：%@", op)
        case .tooManyOps(let count):
            return L10n.format("脚本指令过多（%@ 个，上限 %@ 个）", String(count), String(PluginScript.maxOps))
        case .inputTooLong(let count):
            return L10n.format("输入文本过长（%@ 字符，上限 %@ 字符）", String(count), String(PluginScript.maxInputLength))
        case .outputTooLong:
            return L10n.format("脚本处理结果过长（上限 %@ 字符）", String(PluginScript.maxIntermediateLength))
        case .patternTooLong(let count):
            return L10n.format("正则表达式过长（%@ 字符，上限 %@ 字符）", String(count), String(PluginScript.maxRegexPatternLength))
        case .invalidPattern(let pattern):
            return L10n.format("正则表达式无效：%@", pattern)
        case .regexTooComplex:
            return L10n.t("正则表达式可能发生灾难性回溯（嵌套量词或量词化的分支），已拒绝执行")
        case .regexTimedOut:
            return L10n.format("正则匹配超过 %@ 秒，已中止", String(Int(PluginScript.regexTimeout)))
        case .regexBusy:
            return L10n.t("正则匹配任务过多，请稍后重试")
        case .scriptTimedOut:
            return L10n.format("脚本处理总时长超过 %@ 秒，已中止", String(Int(PluginScript.totalRegexBudget)))
        }
    }
}

enum PluginScript {
    /// 输入文本长度上限。
    static let maxInputLength = 200_000
    /// 中间结果长度上限，避免重复拼接耗尽内存。
    static let maxIntermediateLength = 2_000_000
    static let maxOps = 100
    static let maxRegexPatternLength = 256
    /// 正则只接受较小输入，降低回溯风险。
    static let maxRegexInputLength = 40_000
    static let regexTimeout: TimeInterval = 2
    /// 一条脚本里所有正则操作共享的总预算。
    static let totalRegexBudget: TimeInterval = 4
    static let maxConcurrentRegexRuns = 2

    /// RFC 3986 unreserved 字符集；`transform url_encode` 与脚本 `url_encode` 共用。
    static let urlUnreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func urlEncode(_ text: String) -> String? {
        text.addingPercentEncoding(withAllowedCharacters: urlUnreserved)
    }

    /// 兼容旧调用：任一 op 失败返回 nil。
    static func apply(_ input: String, ops: [PluginOp]) -> String? {
        try? evaluate(input, ops: ops)
    }

    /// 按顺序把 ops 应用到 input；失败时抛出带原因的错误。
    static func evaluate(_ input: String, ops: [PluginOp]) throws -> String {
        guard ops.count <= maxOps else { throw PluginScriptError.tooManyOps(ops.count) }
        guard input.count <= maxInputLength else { throw PluginScriptError.inputTooLong(input.count) }
        let deadline = Date().addingTimeInterval(totalRegexBudget)
        var current = input
        for op in ops {
            current = try applyOne(current, op, deadline: deadline)
            guard current.count <= maxIntermediateLength else {
                throw PluginScriptError.outputTooLong
            }
        }
        return current
    }

    private static func applyOne(_ input: String, _ op: PluginOp, deadline: Date) throws -> String {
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
            guard let from = op.from, let to = op.to else {
                throw PluginScriptError.stepFailed(op.op)
            }
            return try regexReplace(input, from: from, to: to, deadline: deadline)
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
                  ) else { throw PluginScriptError.invalidJSON }
            return String(data: pretty, encoding: .utf8) ?? input
        case "json_get":
            guard let value = jsonGet(input, path: op.path ?? op.value ?? "") else {
                throw PluginScriptError.missingPath
            }
            return value
        case "base64_encode":
            return Data(input.utf8).base64EncodedString()
        case "base64_decode":
            guard let data = Data(base64Encoded: input),
                  let text = String(data: data, encoding: .utf8) else {
                throw PluginScriptError.stepFailed(op.op)
            }
            return text
        case "url_encode":
            guard let encoded = urlEncode(input) else { throw PluginScriptError.stepFailed(op.op) }
            return encoded
        case "url_decode":
            guard let decoded = input.removingPercentEncoding else { throw PluginScriptError.stepFailed(op.op) }
            return decoded
        default:
            throw PluginScriptError.unknownOp(op.op)
        }
    }

    // MARK: 正则（限长 + 回溯启发式 + 专用线程超时）

    private static let regexLock = NSLock()
    private static var activeRegexRuns = 0

    private final class RegexResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Result<String, PluginScriptError>?

        func set(_ value: Result<String, PluginScriptError>) {
            lock.lock()
            result = value
            lock.unlock()
        }

        func get() -> Result<String, PluginScriptError>? {
            lock.lock()
            defer { lock.unlock() }
            return result
        }
    }

    private static func regexReplace(
        _ input: String,
        from: String,
        to: String,
        deadline: Date
    ) throws -> String {
        guard !from.isEmpty else { return input }
        guard from.count <= maxRegexPatternLength else {
            throw PluginScriptError.patternTooLong(from.count)
        }
        guard input.count <= maxRegexInputLength else {
            throw PluginScriptError.inputTooLong(input.count)
        }
        guard !hasNestedQuantifier(from) else {
            throw PluginScriptError.regexTooComplex
        }
        let remaining = deadline.timeIntervalSinceNow
        guard remaining > 0.05 else { throw PluginScriptError.scriptTimedOut }

        regexLock.lock()
        if activeRegexRuns >= maxConcurrentRegexRuns {
            regexLock.unlock()
            throw PluginScriptError.regexBusy
        }
        activeRegexRuns += 1
        regexLock.unlock()

        let timeout = min(regexTimeout, remaining)
        let box = RegexResultBox()
        let semaphore = DispatchSemaphore(value: 0)
        // 放在专用线程而不是 Swift 并发池：即使 ICU 回溯失控，也只占用这条线程，
        // 调用方在 timeout 后返回错误；activeRegexRuns 在自然结束前一直占位，防止无限堆积。
        let thread = Thread {
            let outcome: Result<String, PluginScriptError>
            do {
                let regex = try NSRegularExpression(pattern: from)
                let range = NSRange(input.startIndex..., in: input)
                outcome = .success(regex.stringByReplacingMatches(in: input, range: range, withTemplate: to))
            } catch {
                outcome = .failure(.invalidPattern(from))
            }
            box.set(outcome)
            semaphore.signal()
            regexLock.lock()
            activeRegexRuns = max(activeRegexRuns - 1, 0)
            regexLock.unlock()
        }
        thread.name = "toolbox.plugin.regex"
        thread.qualityOfService = .userInitiated
        thread.start()

        if semaphore.wait(timeout: .now() + timeout) == .timedOut {
            throw PluginScriptError.regexTimedOut
        }
        guard let outcome = box.get() else { throw PluginScriptError.regexTimedOut }
        return try outcome.get()
    }

    /// 粗粒度拒绝 `(a+)+`、`(a|aa)+` 这类可能指数回溯的表达式。
    private static func hasNestedQuantifier(_ pattern: String) -> Bool {
        struct Frame {
            var hasQuantifier = false
            var hasAlternation = false
        }
        let chars = Array(pattern)
        var frames: [Frame] = []

        func isQuantifierStart(_ index: Int) -> Bool {
            guard index < chars.count else { return false }
            let ch = chars[index]
            if ch == "*" || ch == "+" || ch == "?" { return true }
            if ch == "{" {
                var j = index + 1
                var digits = 0
                while j < chars.count, chars[j].isNumber { j += 1; digits += 1 }
                guard digits > 0 else { return false }
                if j < chars.count, chars[j] == "," {
                    j += 1
                    while j < chars.count, chars[j].isNumber { j += 1 }
                }
                return j < chars.count && chars[j] == "}"
            }
            return false
        }

        func skipQuantifier(_ index: inout Int) {
            if index < chars.count, chars[index] == "{" {
                while index < chars.count, chars[index] != "}" { index += 1 }
            }
            if index < chars.count { index += 1 }
            if index < chars.count, chars[index] == "?" || chars[index] == "+" { index += 1 }
        }

        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" {
                i += 2
                continue
            }
            if ch == "[" {
                i += 1
                while i < chars.count {
                    if chars[i] == "\\" { i += 2; continue }
                    if chars[i] == "]" { i += 1; break }
                    i += 1
                }
                if i < chars.count, isQuantifierStart(i) {
                    if let last = frames.indices.last { frames[last].hasQuantifier = true }
                    skipQuantifier(&i)
                }
                continue
            }
            if ch == "(" {
                frames.append(Frame())
                i += 1
                continue
            }
            if ch == ")" {
                let frame = frames.popLast() ?? Frame()
                i += 1
                var quantified = false
                if i < chars.count, isQuantifierStart(i) {
                    quantified = true
                    skipQuantifier(&i)
                }
                if quantified, frame.hasQuantifier || frame.hasAlternation {
                    return true
                }
                if let last = frames.indices.last {
                    frames[last].hasQuantifier = frames[last].hasQuantifier || quantified
                }
                continue
            }
            if ch == "|" {
                if let last = frames.indices.last { frames[last].hasAlternation = true }
                i += 1
                continue
            }
            if isQuantifierStart(i) {
                if let last = frames.indices.last { frames[last].hasQuantifier = true }
                skipQuantifier(&i)
                continue
            }
            i += 1
        }
        return false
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
