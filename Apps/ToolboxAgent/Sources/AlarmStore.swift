import Combine
import Foundation

/// 闹钟列表的本地持久化（JSON，原子写）。
final class AlarmStore: ObservableObject {
    static let shared = AlarmStore()

    @Published private(set) var alarms: [Alarm] = []

    private let loadsFromDisk: Bool

    init(loadsFromDisk: Bool = true) {
        self.loadsFromDisk = loadsFromDisk
        if loadsFromDisk {
            load()
        }
    }

    private var fileURL: URL {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/modules/com.toolbox.alarm", isDirectory: true)
        return dir.appendingPathComponent("alarms.json")
    }

    var sortedAlarms: [Alarm] {
        alarms.sorted { lhs, rhs in
            if lhs.isEnabled != rhs.isEnabled { return lhs.isEnabled }
            let left = lhs.fireDate ?? lhs.createdAt
            let right = rhs.fireDate ?? rhs.createdAt
            if left != right { return left < right }
            return lhs.createdAt < rhs.createdAt
        }
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            alarms = try JSONDecoder().decode([Alarm].self, from: data)
        } catch {
            StoreFile.recoverCorrupt(fileURL, label: "AlarmStore")
            alarms = []
        }
    }

    func persist() {
        guard loadsFromDisk else { return }
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(alarms)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("AlarmStore persist failed: \(error)")
        }
    }

    func add(_ alarm: Alarm) {
        var value = alarm
        value.refreshFireDate()
        alarms.append(value)
        persist()
    }

    func update(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        var value = alarm
        if value.isEnabled {
            value.refreshFireDate()
        } else {
            value.fireDate = nil
        }
        alarms[index] = value
        persist()
    }

    func delete(id: UUID) {
        alarms.removeAll { $0.id == id }
        persist()
    }

    func setEnabled(id: UUID, enabled: Bool) {
        guard let index = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[index].isEnabled = enabled
        if enabled {
            alarms[index].refreshFireDate()
        } else {
            alarms[index].fireDate = nil
        }
        persist()
    }

    /// 取当前到点、需要触发的闹钟，并顺手把状态推进到下一次。
    func takeDueAlarms(now: Date = Date()) -> [Alarm] {
        var due: [Alarm] = []
        var changed = false

        for index in alarms.indices {
            guard alarms[index].isEnabled,
                  let fireDate = alarms[index].fireDate,
                  fireDate <= now
            else { continue }

            let fired = alarms[index]
            due.append(fired)
            alarms[index].lastFiredAt = now

            if fired.mode == .countdown || fired.repeatWeekdays.isEmpty {
                // 一次性闹钟：触发后关闭
                alarms[index].isEnabled = false
                alarms[index].fireDate = nil
            } else {
                // 循环闹钟：直接排下一次
                alarms[index].fireDate = fired.computeNextFire(from: now.addingTimeInterval(1))
            }
            changed = true
        }

        if changed {
            persist()
        }
        return due
    }

    /// 给测试 / 预览用的示例数据。
    func fillSamplesForPreview() {
        var countdown = Alarm(
            title: "喝水提醒",
            content: "起来活动一下，顺便接杯水。",
            mode: .countdown,
            countdownSeconds: 300
        )
        countdown.fireDate = Date().addingTimeInterval(300)
        countdown.background = AlarmBackground(kind: .gradient, topHex: "FF9A7B", bottomHex: "F0568C")

        var scheduled = Alarm(
            title: "站会",
            content: "每日站会，同步进度。",
            mode: .scheduled,
            scheduledDate: Date().addingTimeInterval(3600),
            repeatWeekdays: [2, 3, 4, 5, 6]
        )
        scheduled.background = AlarmBackground(kind: .gradient, topHex: "6FB8FF", bottomHex: "8B5CF6")
        scheduled.soundMode = .periodic
        scheduled.refreshFireDate()

        alarms = [countdown, scheduled]
    }
}
