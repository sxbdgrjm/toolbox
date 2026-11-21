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
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        if let loaded = StoreFile.load([Alarm].self, from: fileURL) {
            alarms = loaded
            persist() // 旧格式顺手升级
        } else {
            StoreFile.recoverCorrupt(fileURL, label: "AlarmStore")
            alarms = []
        }
    }

    func persist() {
        guard loadsFromDisk else { return }
        do {
            try StoreFile.save(alarms, to: fileURL)
        } catch {
            NSLog("AlarmStore persist failed: \(error)")
        }
    }

    func add(_ alarm: Alarm) {
        var value = alarm
        value.refreshFireDate()
        alarms.append(value)
        persist()
        syncNotifications()
    }

    func update(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        let old = alarms[index]
        var value = alarm

        if value.isEnabled {
            let durationChanged = value.mode == .countdown
                && old.mode == .countdown
                && value.countdownSeconds != old.countdownSeconds
            if old.mode != value.mode || durationChanged {
                value.refreshFireDate()
            } else if let oldFire = old.fireDate, oldFire > Date() {
                // 只改标题/背景/提示音时保留剩余时间，不重新开始倒计时
                value.fireDate = oldFire
            } else {
                value.refreshFireDate()
            }
        } else {
            value.fireDate = nil
        }

        alarms[index] = value
        persist()
        syncNotifications()
    }

    func delete(id: UUID) {
        alarms.removeAll { $0.id == id }
        persist()
        syncNotifications()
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
        syncNotifications()
    }

    /// 取当前到点、需要触发的闹钟，并顺手把状态推进到下一次。
    func takeDueAlarms(now: Date = Date()) -> [Alarm] {
        var due: [Alarm] = []
        var changed = false

        // 错过太久的提醒不再弹窗（避免启动时弹出昨天的倒计时）
        let grace: TimeInterval = 5 * 60

        for index in alarms.indices {
            guard alarms[index].isEnabled,
                  let fireDate = alarms[index].fireDate,
                  fireDate <= now
            else { continue }

            let fired = alarms[index]

            if now.timeIntervalSince(fireDate) > grace {
                if fired.mode == .countdown || fired.repeatWeekdays.isEmpty {
                    alarms[index].isEnabled = false
                    alarms[index].fireDate = nil
                } else {
                    alarms[index].fireDate = fired.computeNextFire(from: now)
                }
                changed = true
                continue
            }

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
            syncNotifications()
        }
        return due
    }

    // MARK: - 系统通知

    /// 把闹钟列表同步给系统通知中心：
    /// 新增 / 更新 / 启用时按 fireDate 排定，删除 / 关闭时取消。
    /// 预览、自检用的内存 Store（loadsFromDisk == false）不打扰通知中心。
    private func syncNotifications() {
        guard loadsFromDisk else { return }
        AlarmNotificationScheduler.shared.sync(with: alarms)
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
