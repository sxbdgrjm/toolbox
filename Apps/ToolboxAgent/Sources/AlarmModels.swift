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
        let names = ["日", "一", "二", "三", "四", "五", "六"]
        let index = min(max(weekday - 1, 0), 6)
        return names[index]
    }

    static func repeatText(_ days: [Int]) -> String {
        let set = Set(days)
        if set.isEmpty { return "不重复" }
        if set.count == 7 { return "每天" }
        if set == Set([2, 3, 4, 5, 6]) { return "工作日" }
        return displayOrder.filter { set.contains($0) }.map { "周" + shortName($0) }.joined(separator: " ")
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
            if hours > 0 { return String(format: "倒计时 %d:%02d:%02d", hours, minutes, secs) }
            return String(format: "倒计时 %02d:%02d", minutes, secs)
        case .scheduled:
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "zh_CN")
            formatter.dateFormat = "HH:mm"
            let time = formatter.string(from: scheduledDate)
            if repeatWeekdays.isEmpty {
                formatter.dateFormat = "M月d日 HH:mm"
                return formatter.string(from: scheduledDate)
            }
            return "\(time) · \(AlarmWeekday.repeatText(repeatWeekdays))"
        }
    }

    var nextFireText: String {
        guard isEnabled else { return "已关闭" }
        guard let fireDate else { return "待设置" }
        if fireDate <= Date() { return "即将触发" }

        let calendar = Calendar.current
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "zh_CN")
        timeFormatter.dateFormat = "HH:mm"

        if calendar.isDateInToday(fireDate) {
            return "今天 \(timeFormatter.string(from: fireDate))"
        }
        if calendar.isDateInTomorrow(fireDate) {
            return "明天 \(timeFormatter.string(from: fireDate))"
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: fireDate)
    }
}


extension Color {
    /// 从弹窗配置里的十六进制字符串取色（Agent target 没有主 App 的 hexString 扩展）。
    init(alarmHex hex: String, fallback: UInt32 = 0xF0568C) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt32(cleaned, radix: 16) ?? fallback
        self.init(hex: value)
    }
}
