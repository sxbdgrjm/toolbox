import Combine
import Foundation

/// 闹钟列表的本地持久化（JSON，原子写）。
final class AlarmStore: ObservableObject {
    static let shared = AlarmStore()

    @Published private(set) var alarms: [Alarm] = []
    /// 加载阶段的问题（损坏已备份 / 版本过高 / 备份失败），供界面或日志提示，不写入日志路径。
    @Published private(set) var loadError: String?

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
        guard loadsFromDisk else { return }
        switch StoreFile.loadResult([Alarm].self, from: fileURL) {
        case .missing:
            return
        case .loaded(let loaded):
            loadError = nil
            alarms = loaded.map { $0.normalized() }
            persist() // 旧格式顺手升级
            // 加载后与通知中心对账：上一进程遗留的、已删除/已关闭闹钟的通知会被取消。
            syncNotifications()
        case .corrupt:
            do {
                _ = try StoreFile.recoverCorrupt(fileURL, label: "AlarmStore")
                alarms = []
                loadError = L10n.t("闹钟数据文件损坏，原文件已备份；已使用空列表")
                syncNotifications()
            } catch {
                // 备份失败时保留原文件与当前内存，绝不继续 persist 覆盖。
                loadError = L10n.t("闹钟数据文件损坏且备份失败，原文件已保留")
                let ns = error as NSError
                NSLog("AlarmStore: 备份损坏文件失败（domain=%@, code=%ld）", ns.domain, ns.code)
            }
        case .unsupportedVersion:
            // 更高版本写入的数据：保留原文件、不清空、不覆盖；本次不加载。
            loadError = L10n.t("闹钟数据由更高版本写入，请升级 App")
            alarms = []
        }
    }

    func persist() {
        guard loadsFromDisk else { return }
        do {
            try StoreFile.save(alarms, to: fileURL)
        } catch {
            let ns = error as NSError
            NSLog("AlarmStore: 持久化失败（domain=%@, code=%ld）", ns.domain, ns.code)
        }
    }

    func add(_ alarm: Alarm) {
        var value = alarm.normalized()
        value.refreshFireDate()
        alarms.append(value)
        persist()
        syncNotifications()
    }

    func update(_ alarm: Alarm) {
        guard let index = alarms.firstIndex(where: { $0.id == alarm.id }) else { return }
        let old = alarms[index]
        var value = alarm.normalized()

        if value.isEnabled {
            value.lastMissedAt = nil
            // 只有“调度字段”未变化时才保留旧的触发时间（只改标题 / 背景 / 提示音）。
            let schedulingChanged: Bool
            switch value.mode {
            case .countdown:
                schedulingChanged = old.mode != .countdown
                    || old.countdownSeconds != value.countdownSeconds
            case .scheduled:
                schedulingChanged = old.mode != .scheduled
                    || old.scheduledDate != value.scheduledDate
                    || Set(old.repeatWeekdays) != Set(value.repeatWeekdays)
            }

            if !schedulingChanged, let oldFire = old.fireDate, oldFire > Date() {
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
            alarms[index].lastMissedAt = nil
            alarms[index].refreshFireDate()
            // C26-10：过期的一次性指定日期闹钟不能“开着但永远不响”；开启时自动顺延到明天同一时刻。
            if alarms[index].fireDate == nil, alarms[index].mode == .scheduled, alarms[index].repeatWeekdays.isEmpty {
                let calendar = Calendar.current
                let time = calendar.dateComponents([.hour, .minute, .second], from: alarms[index].scheduledDate)
                var next = calendar.date(
                    bySettingHour: time.hour ?? 9,
                    minute: time.minute ?? 0,
                    second: time.second ?? 0,
                    of: Date().addingTimeInterval(86_400)
                ) ?? Date().addingTimeInterval(86_400)
                if next <= Date() { next = calendar.date(byAdding: .day, value: 1, to: next) ?? next }
                alarms[index].scheduledDate = next
                alarms[index].refreshFireDate()
            }
            if alarms[index].fireDate == nil {
                alarms[index].isEnabled = false
                loadError = L10n.t("该闹钟时间已过期，无法启用；请先编辑时间。")
            }
        } else {
            alarms[index].fireDate = nil
        }
        persist()
        syncNotifications()
    }

    /// 是否存在已到点、待处理的启用闹钟（用于让「试响」让位给真实提醒）。
    func hasDueAlarm(now: Date = Date()) -> Bool {
        alarms.contains { alarm in
            guard alarm.isEnabled, let fireDate = alarm.fireDate else { return false }
            return fireDate <= now
        }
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

            // 与 lastFiredAt 对账：这次触发已经处理过（例如状态推进前异常退出）时不再重复弹窗。
            let alreadyHandled = alarms[index].lastFiredAt.map { $0 >= fireDate } ?? false

            if now.timeIntervalSince(fireDate) > grace {
                if alarms[index].mode == .countdown || alarms[index].repeatWeekdays.isEmpty {
                    alarms[index].isEnabled = false
                    alarms[index].fireDate = nil
                    if alarms[index].mode == .scheduled, alarms[index].repeatWeekdays.isEmpty {
                        alarms[index].lastMissedAt = now
                    }
                } else {
                    alarms[index].fireDate = alarms[index].computeNextFire(from: now)
                }
                changed = true
                continue
            }

            let fired = alarms[index]
            alarms[index].lastFiredAt = now
            alarms[index].lastMissedAt = nil

            if fired.mode == .countdown || fired.repeatWeekdays.isEmpty {
                // 一次性闹钟：触发后关闭
                alarms[index].isEnabled = false
                alarms[index].fireDate = nil
            } else {
                // 循环闹钟：直接排下一次
                alarms[index].fireDate = fired.computeNextFire(from: now.addingTimeInterval(1))
            }
            changed = true
            if !alreadyHandled {
                due.append(fired)
            }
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
            title: L10n.t("喝水提醒"),
            content: L10n.t("起来活动一下，顺便接杯水。"),
            mode: .countdown,
            countdownSeconds: 300
        )
        countdown.fireDate = Date().addingTimeInterval(300)
        countdown.background = AlarmBackground(kind: .gradient, topHex: "FF9A7B", bottomHex: "F0568C")

        var scheduled = Alarm(
            title: L10n.t("站会"),
            content: L10n.t("每日站会，同步进度。"),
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
