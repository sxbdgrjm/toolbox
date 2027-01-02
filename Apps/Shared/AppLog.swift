import Darwin
import Foundation

/// 本机诊断日志（排错用）：写入 `~/Library/Application Support/Toolbox/logs/toolbox.log`。
/// - 线程安全：所有写/读/清空都串行在专用队列。
/// - 体积可控：单个文件默认 512 KB，超出后轮转为 `toolbox.log.1`，只保留一份旧日志。
/// - 隐私：只记录诊断事件与错误摘要，调用方不得传入 AI Key、剪贴板内容、对话正文等敏感数据。
final class AppLogStore: @unchecked Sendable {
    static let defaultDirectory: URL = FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Toolbox", isDirectory: true)
        .appendingPathComponent("logs", isDirectory: true)

    let directoryURL: URL
    let maxFileBytes: Int
    let maxMessageLength: Int

    private let queue = DispatchQueue(label: "local.toolbox.applog", qos: .utility)
    private let formatter: DateFormatter

    init(
        directoryURL: URL = AppLogStore.defaultDirectory,
        maxFileBytes: Int = 512 * 1024,
        maxMessageLength: Int = 4000
    ) {
        self.directoryURL = directoryURL
        self.maxFileBytes = max(256, maxFileBytes)
        self.maxMessageLength = max(64, maxMessageLength)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        self.formatter = formatter
    }

    var fileURL: URL { directoryURL.appendingPathComponent("toolbox.log", isDirectory: false) }
    var backupURL: URL { directoryURL.appendingPathComponent("toolbox.log.1", isDirectory: false) }
    private var lockURL: URL { directoryURL.appendingPathComponent(".applog.lock", isDirectory: false) }

    /// 05：跨 AppLogStore 实例 / 跨进程的排他文件锁；覆盖“大小检查 → 轮转 → 创建 → 追加 / 清空 / 读取”。
    private func withFileLock<T>(_ body: () throws -> T) rethrows -> T {
        try? createDirectoryIfNeeded()
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return try body() }
        defer {
            _ = flock(fd, LOCK_UN)
            close(fd)
        }
        while flock(fd, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            break
        }
        return try body()
    }

    func info(_ category: String, _ message: String) { append(level: "INFO", category: category, message: message) }
    func warning(_ category: String, _ message: String) { append(level: "WARN", category: category, message: message) }
    func error(_ category: String, _ message: String) { append(level: "ERROR", category: category, message: message) }

    /// 确保日志目录存在（用于“打开日志目录”前创建，失败时静默）。
    func ensureDirectory() {
        queue.sync {
            try? self.createDirectoryIfNeeded()
        }
    }

    /// 读取最近日志（先读旧轮转文件再读当前文件，只保留末尾 `maxBytes` 字节）。
    func recentText(maxBytes: Int = 256 * 1024) -> String {
        let snapshot = queue.sync {
            withFileLock {
            let limit = max(1024, maxBytes)
            let backup = (try? Data(contentsOf: backupURL)) ?? Data()
            let current = (try? Data(contentsOf: fileURL)) ?? Data()
            var combined = backup + current
            var droppedHead = false
            if combined.count > limit {
                combined = Data(combined.suffix(limit))
                droppedHead = true
            }
            guard !combined.isEmpty else { return "" }
            var text = String(decoding: combined, as: UTF8.self)
            if droppedHead, let newline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: newline)...])
            }
            return text
            }
        }
        // 旧版日志也先脱敏，再显示或复制。正则处理在锁外执行。
        return LogPrivacy.redact(snapshot)
    }

    func clear() {
        queue.sync {
            withFileLock {
                try? FileManager.default.removeItem(at: fileURL)
                try? FileManager.default.removeItem(at: backupURL)
            }
        }
    }

    func totalBytes() -> Int64 {
        queue.sync {
            withFileLock {
                [fileURL, backupURL].reduce(Int64(0)) { total, url in
                    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
                    return total + size
                }
            }
        }
    }

    // MARK: - 写入

    private func append(level: String, category: String, message: String) {
        let date = Date()
        // 同步写入：日志量很小，但退出/重启前的最后一条（如安装成功、重启失败）必须落盘，不能被异步队列丢掉。
        queue.sync {
            self.withFileLock {
                self.writeLocked(level: level, category: category, message: message, date: date)
            }
        }
    }

    private func createDirectoryIfNeeded() throws {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: directoryURL.path, isDirectory: &isDirectory) {
            return
        }
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
    }

    private static func sanitize(_ input: String, maxLength: Int) -> String {
        let flat = input
            .replacingOccurrences(of: "\r\n", with: " ⏎ ")
            .replacingOccurrences(of: "\n", with: " ⏎ ")
            .replacingOccurrences(of: "\r", with: " ⏎ ")
            .replacingOccurrences(of: "\t", with: " ")
        var text = LogPrivacy.redact(flat)
        if text.count > maxLength {
            text = String(text.prefix(maxLength)) + "…"
        }
        return text
    }

    private func writeLocked(level: String, category: String, message: String, date: Date) {
        let fileManager = FileManager.default
        do {
            try createDirectoryIfNeeded()
            let cleanCategory = Self.sanitize(category, maxLength: 32)
            let cleanMessage = Self.sanitize(message, maxLength: maxMessageLength)
            let line = "\(formatter.string(from: date)) [\(level)] [\(cleanCategory)] \(cleanMessage)\n"
            let data = Data(line.utf8)

            // 05：整个大小检查 + 轮转 + 追加都在跨进程文件锁内完成。
            let currentSize = (try? fileManager.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.intValue ?? 0
            if currentSize > 0 && currentSize + data.count > maxFileBytes {
                try? fileManager.removeItem(at: backupURL)
                try? fileManager.moveItem(at: fileURL, to: backupURL)
                try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backupURL.path)
            }
            // 追加写：不依赖 seekToEnd 与 write 的时序；处理 EINTR 和短写。
            let fd = open(fileURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o600)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { close(fd) }
            try data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                guard let base = raw.baseAddress else { return }
                var offset = 0
                while offset < raw.count {
                    let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                    if written < 0 {
                        if errno == EINTR { continue }
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                    if written == 0 { break }
                    offset += written
                }
            }
            try? fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            // 诊断日志写入失败不能影响主流程，静默忽略。
        }
    }
}

enum AppLog {
    static let shared = AppLogStore()
    private static let isSelfTest = ProcessInfo.processInfo.arguments.contains("--self-test")

    private static let defaults = UserDefaults(suiteName: SharedKeys.suiteName)

    static func trace(_ operation: DiagnosticOperation) -> DiagnosticTrace? {
        guard !isSelfTest, defaults?.bool(forKey: SharedKeys.detailedDiagnostics) == true else { return nil }
        return DiagnosticTrace(operation, store: shared) {
            defaults?.bool(forKey: SharedKeys.detailedDiagnostics) == true
        }
    }

    static var directoryURL: URL { shared.directoryURL }
    static var fileURL: URL { shared.fileURL }

    static func info(_ category: String, _ message: String) {
        guard !isSelfTest else { return }
        shared.info(category, message)
    }

    static func warning(_ category: String, _ message: String) {
        guard !isSelfTest else { return }
        shared.warning(category, message)
    }

    static func error(_ category: String, _ message: String) {
        guard !isSelfTest else { return }
        shared.error(category, message)
    }

    static func recentText(maxBytes: Int = 256 * 1024) -> String {
        shared.recentText(maxBytes: maxBytes)
    }

    static func clear() {
        shared.clear()
    }

    static func totalBytes() -> Int64 {
        shared.totalBytes()
    }

    static func ensureDirectory() {
        shared.ensureDirectory()
    }
}

/// 固定字段之外的旧消息也需要过滤。先过滤再截断，避免截断后的密钥前缀泄露。
private enum LogPrivacy {
    private static let patterns: [NSRegularExpression] = [
        #"(?i)(?:authorization|(?:set-)?cookie|(?:x[-_])?api[-_ ]?key|(?:access|refresh|id|auth)?[-_ ]?token|password|secret|clipboard|prompt|command|cmd|剪贴板|命令)[\"']?\s*[:=：]\s*[^\r\n]*"#,
        #"(?i)\b(?:bearer|basic|api[-_ ]?key|token)[ \t]+[^\s,;]+|\b(?:sk-|gh[pousr]_|github_pat_|xox[baprs]-)[\w.-]+|\beyJ[\w-]+\.[\w-]+\.[\w-]+"#,
        #"(?i)(?:https?://|file://|/Users/|~/|/private/|/Volumes/|/var/folders/|/tmp/)[^\r\n]*"#
    ].map { try! NSRegularExpression(pattern: $0) }

    static func redact(_ value: String) -> String {
        patterns.reduce(value) { text, regex in
            regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "[redacted]")
        }
    }
}

enum LogLevel: String, CaseIterable {
    case info = "INFO", warning = "WARN", error = "ERROR"
}

struct LogEntry: Identifiable {
    let id: Int
    let time: String
    let level: LogLevel
    let detail: String
    let line: String

    struct Event {
        let operation, requestID, ms, resultTitle: String
        let http, exitCode: String?
    }

    // 只在可见行解析，旧版或残缺行仍按原文显示。
    var event: Event? {
        guard detail.hasPrefix("[Detail] ") else { return nil }
        var fields: [Substring: String] = [:]
        for field in detail.split(separator: " ").dropFirst() {
            let pair = field.split(separator: "=", maxSplits: 1)
            if pair.count == 2 { fields[pair[0]] = String(pair[1]) }
        }
        let titles = ["ok": "成功", "failed": "失败", "timeout": "超时", "cancelled": "已取消", "missing": "未找到"]
        guard let op = fields["op"], let id = fields["id"], let ms = fields["ms"],
              let result = fields["result"], let title = titles[result] else { return nil }
        return Event(operation: op, requestID: id, ms: ms, resultTitle: title,
                     http: fields["http"], exitCode: fields["exit"])
    }

    static func parse(_ text: String) -> [LogEntry] {
        text.split(separator: "\n").enumerated().compactMap { index, line in
            let parts = line.split(separator: " ", maxSplits: 3)
            guard parts.count == 4, parts[2].first == "[", parts[2].last == "]",
                  let level = LogLevel(rawValue: String(parts[2].dropFirst().dropLast())) else { return nil }
            return LogEntry(id: index, time: String(parts[1]), level: level,
                            detail: String(parts[3]), line: String(line))
        }
    }

    static func filter(_ rows: [Self], level: LogLevel?, query: String) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let http = term.count == 3 && term.allSatisfy(\.isNumber)
        return rows.filter { row in
            guard level == nil || row.level == level else { return false }
            if http {
                return row.detail.contains("http=\(term)") || row.detail.contains("HTTP \(term)")
                    || row.detail.contains("exit=\(term)") || row.detail.contains("id=\(term)")
            }
            return term.isEmpty || row.detail.localizedCaseInsensitiveContains(term)
        }
    }

    static func copyText(_ rows: [Self]) -> String {
        rows.map(\.line).joined(separator: "\n")
    }
}

/// 操作名只能来自宿主枚举，绝不接收插件自定义标题、输入输出、请求体或密钥。
enum DiagnosticOperation {
    case nativeLoad, chat, stream, connection, search, fileRead, fileWrite, postInstall
    case keyGet, keySet, keyDelete, githubAPI, githubAtom, githubDownload
    case plugin(PluginAction.Kind)

    var name: String {
        switch self {
        case .nativeLoad: return "plugin.nativeLoad"
        case .chat: return "ai.chat"
        case .stream: return "ai.chat.stream"
        case .connection: return "ai.connection"
        case .search: return "web.search"
        case .fileRead: return "file.read"
        case .fileWrite: return "file.write"
        case .postInstall: return "plugin.postInstall"
        case .keyGet: return "keychain.get"
        case .keySet: return "keychain.set"
        case .keyDelete: return "keychain.delete"
        case .githubAPI: return "github.api"
        case .githubAtom: return "github.atom"
        case .githubDownload: return "github.download"
        case .plugin(let kind): return "plugin." + kind.rawValue
        }
    }
}

/// 每个操作独占一个实例。网络回调在其所属任务或主线程修改状态。
final class DiagnosticTrace {
    private let requestID = UUID().uuidString.prefix(12)
    private let start = DispatchTime.now()
    private let operation: DiagnosticOperation
    private let store: AppLogStore
    private let enabled: () -> Bool
    var http: Int?
    var exitCode: Int32?
    var timedOut = false
    var cancelled = false
    var missing = false
    var success = false

    init(_ operation: DiagnosticOperation, store: AppLogStore, enabled: @escaping () -> Bool) {
        self.operation = operation
        self.store = store
        self.enabled = enabled
    }

    func record(_ error: Error) {
        let code = (error as? URLError)?.code
        timedOut = timedOut || code == .timedOut
        cancelled = cancelled || code == .cancelled || error is CancellationError
    }

    func record(_ result: PluginShellResult) {
        exitCode = result.status
        timedOut = result.timedOut
        cancelled = result.cancelled
        success = result.status == 0
    }

    func finish() {
        guard enabled() else { return }
        let ms = (DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1_000_000
        let result = timedOut ? "timeout" : cancelled ? "cancelled" : missing ? "missing" : success ? "ok" : "failed"
        var message = "op=\(operation.name) id=\(requestID)"
        if let http { message += " http=\(http)" }
        if let exitCode { message += " exit=\(exitCode)" }
        message += " ms=\(ms) result=\(result) timeout=\(timedOut) cancelled=\(cancelled)"
        if timedOut || cancelled { store.warning("Detail", message) }
        else if success || missing { store.info("Detail", message) }
        else { store.error("Detail", message) }
    }
}
