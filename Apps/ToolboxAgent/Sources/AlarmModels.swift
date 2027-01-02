import Foundation
import SwiftUI

// MARK: - 闹钟数据模型

enum AlarmMode: String, Codable, CaseIterable, Identifiable {
    case countdown
    case scheduled

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .countdown: return "倒计时"
        case .scheduled: return "定时"
        }
    }
}

enum AlarmSoundMode: String, Codable, CaseIterable, Identifiable {
    case once
    case loop
    case periodic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .once: return "响一次"
        case .loop: return "循环"
        case .periodic: return "周期性"
        }
    }
}

enum AlarmBackgroundKind: String, Codable, CaseIterable, Identifiable {
    case gradient
    case solid
    case image

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gradient: return "渐变"
        case .solid: return "纯色"
        case .image: return "图片"
        }
    }
}

struct AlarmBackground: Codable, Equatable {
    var kind: AlarmBackgroundKind = .gradient
    var topHex: String = "FF9A7B"
    var bottomHex: String = "F0568C"
    var imagePath: String?
}

/// 重复的星期（用 Calendar 的 weekday：1=周日 … 7=周六）。
enum AlarmWeekday {
    static let all: [Int] = [1, 2, 3, 4, 5, 6, 7]

    /// UI 展示顺序：周一 → 周日
    static let displayOrder: [Int] = [2, 3, 4, 5, 6, 7, 1]

    static func shortName(_ weekday: Int) -> String {
        let names = L10n.effectiveLanguage == .en ? ["Su", "Mo", "Tu", "We", "Th", "Fr", "Sa"] : ["日", "一", "二", "三", "四", "五", "六"]
        let index = min(max(weekday - 1, 0), 6)
        return names[index]
    }

    static func label(_ weekday: Int) -> String {
        if L10n.effectiveLanguage == .en {
            return ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][min(max(weekday - 1, 0), 6)]
        }
        return "周" + shortName(weekday)
    }

    /// 过滤非法星期并去重，按 UI 展示顺序（周一 → 周日）排列。
    static func sanitized(_ days: [Int]) -> [Int] {
        let set = Set(days.filter { all.contains($0) })
        return displayOrder.filter { set.contains($0) }
    }

    static func repeatText(_ days: [Int]) -> String {
        let set = Set(days.filter { all.contains($0) })
        if set.isEmpty { return L10n.t("不重复") }
        if set.count == 7 { return L10n.t("每天") }
        if set == Set([2, 3, 4, 5, 6]) { return L10n.t("工作日") }
        return displayOrder.filter { set.contains($0) }.map(label).joined(separator: " ")
    }
}

// MARK: - 范围与校验（导入、解码、编辑器共用同一份规则）

enum AlarmLimits {
    /// 编辑器「时 0...23 / 分 0...59 / 秒 0...59」能表示的最大倒计时。
    static let countdownSeconds: ClosedRange<Int> = 1...86399
    /// 编辑器「间隔 1...120 秒」。
    static let periodicInterval: ClosedRange<Int> = 1...120
    /// 编辑器「停留 3...600 秒」。
    static let popupDuration: ClosedRange<Int> = 3...600
    static let snoozeMinutes: ClosedRange<Int> = 1...(24 * 60)

    static func clamped(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }
}

/// 严格 6 位 RGB 十六进制解析（接受可选的 `#` 前缀）。
/// 不再把 3 位 / 8 位 / 含杂字符的值按 UInt32 截断后渲染，避免“校验通过但颜色不同”。
enum AlarmColorHex {
    static func parse(_ raw: String) -> UInt32? {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("#") { body.removeFirst() }
        guard body.count == 6,
              body.allSatisfy({ $0.isASCII && $0.isHexDigit })
        else { return nil }
        return UInt32(body, radix: 16)
    }

    static func normalized(_ raw: String, fallback: String) -> String {
        guard let value = parse(raw) else { return fallback }
        return String(format: "%06X", value)
    }
}

enum AlarmMediaKind {
    case audio
    case image
}

enum AlarmMediaError: LocalizedError {
    case tooLarge(kind: AlarmMediaKind, limit: Int64)
    case unsupportedType
    case unreadable
    case copyFailed

    var errorDescription: String? {
        switch self {
        case .tooLarge(let kind, let limit):
            let mb = limit / (1024 * 1024)
            return kind == .audio ? L10n.format("音频超过 %@ MB 上限", String(mb)) : L10n.format("图片超过 %@ MB 上限", String(mb))
        case .unsupportedType:
            return L10n.t("不支持的文件类型")
        case .unreadable:
            return L10n.t("无法读取所选文件")
        case .copyFailed:
            return L10n.t("无法保存到闹钟媒体目录")
        }
    }
}

/// 闹钟音频 / 图片的路径白名单（导入清洗与运行时读取共用）。
///
/// 允许的根目录：
/// - `/System/Library/Sounds`、`~/Library/Sounds`（仅音频，系统提示音）
/// - 应用自身媒体目录 `~/Library/Application Support/Toolbox/modules/com.toolbox.alarm/media`
///   （用户在编辑器里选择的图片 / 音频会先复制到这里，再保存路径）
/// - 应用自身的 Resources 目录
///
/// 校验同时做 `standardizedFileURL`（消除 `..`）与 `resolvingSymlinksInPath`（防止符号链接逃逸），
/// 并要求是大小在上限内的常规文件。
enum AlarmMediaPolicy {
    static let maxImageBytes: Int64 = 20 * 1024 * 1024
    static let maxAudioBytes: Int64 = 50 * 1024 * 1024

    static let systemSoundsDirectory = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)

    static var userSoundsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Sounds", isDirectory: true)
    }

    static var alarmModuleDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.alarm", isDirectory: true)
    }

    static var mediaDirectory: URL {
        alarmModuleDirectory.appendingPathComponent("media", isDirectory: true)
    }

    static var resourceDirectory: URL? { Bundle.main.resourceURL }

    static let audioExtensions: Set<String> = ["aiff", "aif", "wav", "mp3", "m4a", "aac", "caf", "flac", "ogg"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "tiff", "tif", "bmp", "webp"]

    static func maxBytes(for kind: AlarmMediaKind) -> Int64 {
        switch kind {
        case .audio: return maxAudioBytes
        case .image: return maxImageBytes
        }
    }

    static func allowedRoots(for kind: AlarmMediaKind) -> [URL] {
        var roots: [URL] = []
        switch kind {
        case .audio:
            roots = [systemSoundsDirectory, userSoundsDirectory, mediaDirectory]
        case .image:
            roots = [mediaDirectory]
        }
        if let resources = resourceDirectory { roots.append(resources) }
        return roots
    }

    private static func isDescendant(_ candidate: URL, of root: URL) -> Bool {
        let rootPath = root.path
        guard !rootPath.isEmpty else { return false }
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        return candidate.path.hasPrefix(prefix) && candidate.path.count > prefix.count
    }

    /// 路径是否位于本模块允许的根目录内（默认同时要求文件存在且不超过大小上限）。
    static func isAllowedPath(_ path: String, kind: AlarmMediaKind, checkFile: Bool = true) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return false }
        let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL
        let resolved = standardized.resolvingSymlinksInPath()
        let inside = allowedRoots(for: kind).contains { root in
            let rootStandardized = root.standardizedFileURL
            let rootResolved = rootStandardized.resolvingSymlinksInPath()
            return isDescendant(standardized, of: rootStandardized)
                && isDescendant(resolved, of: rootResolved)
        }
        guard inside else { return false }
        guard checkFile else { return true }
        guard let values = try? resolved.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { return false }
        return Int64(size) <= maxBytes(for: kind)
    }

    /// 合法则返回标准化后的绝对路径，否则返回 nil（导入 / 解码 / 加载统一置空）。
    static func sanitizedPath(_ path: String?, kind: AlarmMediaKind, checkFile: Bool = true) -> String? {
        guard let path else { return nil }
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isAllowedPath(trimmed, kind: kind, checkFile: checkFile) else { return nil }
        return URL(fileURLWithPath: trimmed).standardizedFileURL.path
    }

    /// 预设提示音名称：只允许字母数字空格下划线连字符，且必须在内置白名单里（防 `../` 路径穿越）。
    static func isValidSoundPreset(_ preset: String) -> Bool {
        guard Alarm.soundPresets.contains(preset) else { return false }
        return preset.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == " " || ch == "_" || ch == "-")
        }
    }

    /// 预设提示音对应的系统音路径；名称非法 / 文件不存在时返回 nil。
    static func systemSoundPath(for preset: String?) -> String? {
        guard let preset, isValidSoundPreset(preset) else { return nil }
        let path = systemSoundsDirectory.appendingPathComponent(preset + ".aiff").path
        return isAllowedPath(path, kind: .audio) ? path : nil
    }

    static func hasAllowedExtension(_ url: URL, kind: AlarmMediaKind) -> Bool {
        let ext = url.pathExtension.lowercased()
        switch kind {
        case .audio: return audioExtensions.contains(ext)
        case .image: return imageExtensions.contains(ext)
        }
    }

    /// 用户通过打开面板选择的媒体：复制到应用自身 media 目录后返回新路径。
    /// 之后保存进 Alarm 的路径一定落在白名单内（NSOpenPanel 仍可选任意位置）。
    static func importUserPickedFile(from source: URL, kind: AlarmMediaKind) throws -> URL {
        let standardized = source.standardizedFileURL
        if isAllowedPath(standardized.path, kind: kind) {
            return standardized
        }
        guard hasAllowedExtension(standardized, kind: kind) else {
            throw AlarmMediaError.unsupportedType
        }
        guard let values = try? standardized.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize
        else { throw AlarmMediaError.unreadable }
        guard Int64(size) <= maxBytes(for: kind) else {
            throw AlarmMediaError.tooLarge(kind: kind, limit: maxBytes(for: kind))
        }

        let fileManager = FileManager.default
        do {
            try fileManager.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        } catch {
            throw AlarmMediaError.copyFailed
        }
        let ext = standardized.pathExtension.lowercased()
        let fileName = UUID().uuidString.lowercased() + (ext.isEmpty ? "" : "." + ext)
        let destination = mediaDirectory.appendingPathComponent(fileName)
        do {
            try fileManager.copyItem(at: standardized, to: destination)
        } catch {
            throw AlarmMediaError.copyFailed
        }
        return destination.standardizedFileURL
    }
}

extension Alarm {
    static let soundPresets: [String] = [
        "Glass", "Ping", "Pop", "Tink", "Funk", "Hero", "Bottle", "Submarine",
    ]

    /// 弹窗「稍后提醒」可选的分钟数。
    static let snoozePresets: [Int] = [5, 10, 15]
}

struct Alarm: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var title: String = "闹钟"
    var content: String = ""
    var mode: AlarmMode = .countdown
    var countdownSeconds: Int = 300
    var scheduledDate: Date = Date().addingTimeInterval(300)
    var repeatWeekdays: [Int] = []
    var isEnabled: Bool = true
    /// 下一次触发的绝对时间，由 AlarmCenter 维护。
    var fireDate: Date?
    var lastFiredAt: Date?
    /// C26-10：超过宽限期被丢弃的一次性闹钟记录“已错过”，供列表提示。
    var lastMissedAt: Date?
    var background: AlarmBackground = AlarmBackground()
    var mainImagePath: String?
    var soundPath: String?
    /// 预设提示音名称（/System/Library/Sounds/<name>.aiff）；为空时用 Glass。
    var soundPreset: String?
    var soundMode: AlarmSoundMode = .loop
    var periodicInterval: Int = 5
    var popupDuration: Int = 12
    var createdAt: Date = Date()

    var repeatDaysSet: Set<Int> {
        get { Set(repeatWeekdays) }
        set { repeatWeekdays = AlarmWeekday.displayOrder.filter { newValue.contains($0) } }
    }

    var isRepeating: Bool { !repeatWeekdays.isEmpty }

    /// 计算下一次触发时间（从 now 起算）；返回 nil 表示不会再触发。
    func computeNextFire(from now: Date = Date()) -> Date? {
        switch mode {
        case .countdown:
            return fireDate
        case .scheduled:
            let calendar = Calendar.current
            let time = calendar.dateComponents([.hour, .minute, .second], from: scheduledDate)

            if repeatWeekdays.isEmpty {
                return scheduledDate
            }

            let repeatSet = Set(repeatWeekdays)
            let today = calendar.startOfDay(for: now)
            for offset in 0...8 {
                guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
                var components = calendar.dateComponents([.year, .month, .day], from: day)
                components.hour = time.hour
                components.minute = time.minute
                components.second = time.second
                guard let candidate = calendar.date(from: components) else { continue }
                let weekday = calendar.component(.weekday, from: candidate)
                if repeatSet.contains(weekday), candidate > now {
                    return candidate
                }
            }
            return nil
        }
    }

    /// 启用 / 保存后刷新下一次触发时间。
    mutating func refreshFireDate(from now: Date = Date()) {
        guard isEnabled else {
            fireDate = nil
            return
        }
        switch mode {
        case .countdown:
            fireDate = now.addingTimeInterval(TimeInterval(max(countdownSeconds, 1)))
        case .scheduled:
            if repeatWeekdays.isEmpty {
                // 过去的时间不再“1 秒后触发”：不设置触发时间，由编辑器阻止保存
                fireDate = scheduledDate > now ? scheduledDate : nil
            } else {
                fireDate = computeNextFire(from: now)
            }
        }
    }

    var modeSubtitle: String {
        switch mode {
        case .countdown:
            let seconds = max(countdownSeconds, 0)
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            let secs = seconds % 60
            if hours > 0 { return L10n.format("倒计时 %d:%02d:%02d", hours, minutes, secs) }
            return L10n.format("倒计时 %02d:%02d", minutes, secs)
        case .scheduled:
            let formatter = DateFormatter()
            formatter.locale = L10n.locale
            formatter.dateFormat = "HH:mm"
            let time = formatter.string(from: scheduledDate)
            if repeatWeekdays.isEmpty {
                formatter.dateFormat = L10n.effectiveLanguage == .en ? "MMM d HH:mm" : "M月d日 HH:mm"
                return formatter.string(from: scheduledDate)
            }
            return "\(time) · \(AlarmWeekday.repeatText(repeatWeekdays))"
        }
    }

    var nextFireText: String {
        guard isEnabled else { return lastMissedAt != nil ? L10n.t("已错过提醒") : L10n.t("已关闭") }
        guard let fireDate else { return L10n.t("待设置") }
        if fireDate <= Date() { return L10n.t("即将触发") }

        let calendar = Calendar.current
        let timeFormatter = DateFormatter()
        timeFormatter.locale = L10n.locale
        timeFormatter.dateFormat = "HH:mm"

        if calendar.isDateInToday(fireDate) {
            return L10n.format("今天 %@", timeFormatter.string(from: fireDate))
        }
        if calendar.isDateInTomorrow(fireDate) {
            return L10n.format("明天 %@", timeFormatter.string(from: fireDate))
        }
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = L10n.effectiveLanguage == .en ? "MMM d HH:mm" : "M月d日 HH:mm"
        return formatter.string(from: fireDate)
    }

    /// 统一清洗（导入、解码、加载、保存前共用）：非法值会被修到编辑器可表示的范围内，
    /// 避免“界面显示被 clamp 的值、模型里却仍是另一个值”。
    mutating func normalizeInPlace() {
        title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if title.isEmpty { title = "闹钟" }

        repeatWeekdays = AlarmWeekday.sanitized(repeatWeekdays)
        countdownSeconds = AlarmLimits.clamped(countdownSeconds, to: AlarmLimits.countdownSeconds)
        periodicInterval = AlarmLimits.clamped(periodicInterval, to: AlarmLimits.periodicInterval)
        popupDuration = AlarmLimits.clamped(popupDuration, to: AlarmLimits.popupDuration)

        background.topHex = AlarmColorHex.normalized(background.topHex, fallback: "FF9A7B")
        background.bottomHex = AlarmColorHex.normalized(background.bottomHex, fallback: "F0568C")

        if let preset = soundPreset, !AlarmMediaPolicy.isValidSoundPreset(preset) {
            soundPreset = nil
        }
        soundPath = AlarmMediaPolicy.sanitizedPath(soundPath, kind: .audio)
        mainImagePath = AlarmMediaPolicy.sanitizedPath(mainImagePath, kind: .image)
        background.imagePath = AlarmMediaPolicy.sanitizedPath(background.imagePath, kind: .image)
    }

    func normalized() -> Alarm {
        var copy = self
        copy.normalizeInPlace()
        return copy
    }
}

// MARK: - 宽松解码（缺字段用默认值，越界值统一归一化）

extension Alarm {
    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case content
        case mode
        case countdownSeconds
        case scheduledDate
        case repeatWeekdays
        case isEnabled
        case fireDate
        case lastFiredAt
        case lastMissedAt
        case background
        case mainImagePath
        case soundPath
        case soundPreset
        case soundMode
        case periodicInterval
        case popupDuration
        case createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = Alarm()
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? defaults.id
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? defaults.title
        content = try container.decodeIfPresent(String.self, forKey: .content) ?? defaults.content
        mode = try container.decodeIfPresent(AlarmMode.self, forKey: .mode) ?? defaults.mode
        countdownSeconds = try container.decodeIfPresent(Int.self, forKey: .countdownSeconds) ?? defaults.countdownSeconds
        scheduledDate = try container.decodeIfPresent(Date.self, forKey: .scheduledDate) ?? defaults.scheduledDate
        repeatWeekdays = try container.decodeIfPresent([Int].self, forKey: .repeatWeekdays) ?? defaults.repeatWeekdays
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? defaults.isEnabled
        fireDate = try container.decodeIfPresent(Date.self, forKey: .fireDate)
        lastFiredAt = try container.decodeIfPresent(Date.self, forKey: .lastFiredAt)
        lastMissedAt = try container.decodeIfPresent(Date.self, forKey: .lastMissedAt)
        background = try container.decodeIfPresent(AlarmBackground.self, forKey: .background) ?? defaults.background
        mainImagePath = try container.decodeIfPresent(String.self, forKey: .mainImagePath)
        soundPath = try container.decodeIfPresent(String.self, forKey: .soundPath)
        soundPreset = try container.decodeIfPresent(String.self, forKey: .soundPreset)
        soundMode = try container.decodeIfPresent(AlarmSoundMode.self, forKey: .soundMode) ?? defaults.soundMode
        periodicInterval = try container.decodeIfPresent(Int.self, forKey: .periodicInterval) ?? defaults.periodicInterval
        popupDuration = try container.decodeIfPresent(Int.self, forKey: .popupDuration) ?? defaults.popupDuration
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? defaults.createdAt
        normalizeInPlace()
    }
}


extension Color {
    /// 从弹窗配置里的十六进制字符串取色（Agent target 没有主 App 的 hexString 扩展）。
    /// 只接受严格 6 位 RGB（可选 `#` 前缀），其余一律回退到 fallback，避免 8 位值被截断成别的颜色。
    init(alarmHex hex: String, fallback: UInt32 = 0xF0568C) {
        let value = AlarmColorHex.parse(hex) ?? fallback
        self.init(hex: value)
    }
}
