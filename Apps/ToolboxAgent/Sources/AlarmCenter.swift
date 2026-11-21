import AppKit
import Foundation
import UserNotifications

// MARK: - 系统通知

/// 本地通知调度：与屏幕右上角的弹窗并存，作为 Agent 不在前台时的提醒兜底。
///
/// - 闹钟新增 / 更新 / 启用后，按剩余时间用 `UNTimeIntervalNotificationTrigger` 排一条通知；
/// - 删除 / 关闭后取消对应通知；
/// - 通知标题、正文用闹钟标题、内容，声音使用系统默认；
/// - 「稍后提醒」用一次性的临时通知，不写进 `AlarmStore`。
///
/// 授权被拒或排定失败只记录日志，不弹错误、不打断用户操作（面板弹窗始终保留）。
final class AlarmNotificationScheduler {
    static let shared = AlarmNotificationScheduler()

    /// 稍后提醒通知的 identifier 前缀，避免和真实闹钟（用 alarm.id）混淆。
    static let snoozeIdentifierPrefix = "snooze."

    private let center = UNUserNotificationCenter.current()
    private let lock = NSLock()
    /// 当前进程已经排定的闹钟通知 identifier，用于「删除 / 关闭 / 改时间」时的差量取消。
    private var scheduledAlarmIdentifiers: Set<String> = []
    private var loggedFailure = false

    private init() {}

    // MARK: 授权

    /// App 启动时请求授权；失败 / 被拒绝只记录日志。
    func requestAuthorizationIfNeeded() {
        center.getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                self?.center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    if let error {
                        NSLog("AlarmCenter: 请求系统通知授权失败（仅使用面板弹窗）：\(error.localizedDescription)")
                    } else if !granted {
                        NSLog("AlarmCenter: 未获得系统通知授权，仅使用面板弹窗")
                    } else {
                        // 授权前 add 可能失败，授权成功后补排一次
                        Task { @MainActor in
                            AlarmCenter.shared.rescheduleNotifications()
                        }
                    }
                }
            case .denied:
                NSLog("AlarmCenter: 系统通知权限被拒绝，仅使用面板弹窗")
            default:
                break
            }
        }
    }

    // MARK: 排定 / 取消

    /// 与 AlarmStore 的完整闹钟列表对齐：新增 / 更新排新通知，删除 / 关闭取消旧通知。
    func sync(with alarms: [Alarm]) {
        let requests = Self.requests(for: alarms)
        let identifiers = Set(requests.map(\.identifier))

        lock.lock()
        let stale = scheduledAlarmIdentifiers.subtracting(identifiers)
        scheduledAlarmIdentifiers = identifiers
        lock.unlock()

        if !stale.isEmpty {
            center.removePendingNotificationRequests(withIdentifiers: Array(stale))
        }
        for request in requests {
            add(request)
        }
    }

    /// 立即触发一条系统通知（计时器结束等场景兜底）。
    func fireNow(for alarm: Alarm) {
        let request = UNNotificationRequest(
            identifier: "timer." + UUID().uuidString,
            content: Self.content(for: alarm),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        add(request)
    }

    /// 「稍后提醒」：一次性临时通知，触发时间 = 现在 + 指定分钟数。
    func scheduleSnooze(for alarm: Alarm, minutes: Int) {
        let identifier = Self.snoozeIdentifierPrefix + alarm.id.uuidString
        let interval = max(TimeInterval(minutes * 60), 1)
        let request = UNNotificationRequest(
            identifier: identifier,
            content: Self.content(for: alarm),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        )
        add(request)
    }

    // MARK: 构建

    private static func requests(for alarms: [Alarm]) -> [UNNotificationRequest] {
        let now = Date()
        var requests: [UNNotificationRequest] = []
        for alarm in alarms where alarm.isEnabled {
            // 已到点 / 已过期的交给弹窗逻辑处理，避免通知迟到或与弹窗重复
            guard let fireDate = alarm.fireDate, fireDate.timeIntervalSince(now) >= 1 else { continue }
            let interval = max(fireDate.timeIntervalSinceNow, 1)
            requests.append(
                UNNotificationRequest(
                    identifier: alarm.id.uuidString,
                    content: content(for: alarm),
                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                )
            )
        }
        return requests
    }

    private static func content(for alarm: Alarm) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        let title = alarm.title.trimmingCharacters(in: .whitespacesAndNewlines)
        content.title = title.isEmpty ? "闹钟" : title
        let body = alarm.content.trimmingCharacters(in: .whitespacesAndNewlines)
        content.body = body.isEmpty ? alarm.modeSubtitle : body
        content.sound = .default
        content.threadIdentifier = "toolbox.alarm"
        return content
    }

    private func add(_ request: UNNotificationRequest) {
        center.add(request) { [weak self] error in
            guard let error else { return }
            guard self?.markFailureLogged() == true else { return }
            NSLog("AlarmCenter: 排定系统通知失败（仅使用面板弹窗）：\(error.localizedDescription)")
        }
    }

    /// 通知不可用时避免每次排定都刷日志，只记录第一条失败原因。
    private func markFailureLogged() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !loggedFailure else { return false }
        loggedFailure = true
        return true
    }
}

// MARK: - 闹钟调度

/// 闹钟调度：每秒检查到点闹钟，弹出右上角弹窗并播放提示音，同时维护系统通知。
@MainActor
final class AlarmCenter {
    static let shared = AlarmCenter()

    /// 稍后提醒的临时项：只存在于内存，不写进 AlarmStore。
    private struct TemporaryReminder {
        var alarm: Alarm
        var fireDate: Date
    }

    private var timer: Timer?
    private var queue: [Alarm] = []
    private var temporaryReminders: [TemporaryReminder] = []
    private var started = false

    private init() {}

    func activate() {
        guard !started else { return }
        started = true

        AlarmPopupController.shared.onDismissed = { [weak self] in
            self?.showNextIfNeeded()
        }
        AlarmPopupController.shared.onSnooze = { [weak self] alarm, minutes in
            self?.snooze(alarm, minutes: minutes)
        }

        // 系统通知：启动时请求授权（失败只记录日志），并把已有闹钟对齐到通知中心
        AlarmNotificationScheduler.shared.requestAuthorizationIfNeeded()
        rescheduleNotifications()

        // 预热计时器：重启前没结束的倒计时 / 秒表在启动时立即恢复，到点弹窗不依赖面板是否打开
        _ = TimerCenter.shared

        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 按 AlarmStore 当前数据重新对齐系统通知（启动时兜底；日常增删改由 AlarmStore 直接同步）。
    func rescheduleNotifications() {
        AlarmNotificationScheduler.shared.sync(with: AlarmStore.shared.alarms)
    }

    /// 供模块里的「试响」按钮使用：立刻弹一次，但不改变闹钟状态。
    /// 如果当前已有弹窗，直接换掉，避免排队造成延迟。
    func testFire(_ alarm: Alarm) {
        // show 内部会先丢弃旧弹窗，这里不要再关一次
        AlarmPopupController.shared.show(alarm)
    }

    /// 稍后提醒：用同一个闹钟的标题 / 内容创建一次性临时提醒（不写进 AlarmStore）。
    /// 到点后复用现有弹窗，并在系统通知中心排一条本地通知。
    func snooze(_ alarm: Alarm, minutes: Int = 10) {
        let clamped = min(max(minutes, 1), 24 * 60)
        let fireDate = Date().addingTimeInterval(TimeInterval(clamped * 60))

        var reminder = alarm
        reminder.id = UUID() // 临时项独立 id，避免占用原闹钟的通知 identifier
        reminder.isEnabled = true
        reminder.fireDate = fireDate
        reminder.lastFiredAt = nil

        temporaryReminders.append(TemporaryReminder(alarm: reminder, fireDate: fireDate))
        AlarmNotificationScheduler.shared.scheduleSnooze(for: reminder, minutes: clamped)
        NSLog("AlarmCenter: 稍后提醒 \(clamped) 分钟（\(reminder.title)）")
    }

    // MARK: - 调度循环

    private func tick() {
        // 「稍后提醒」到点优先；当前有弹窗时等下一次 tick，避免打断正在展示的提醒。
        if !AlarmPopupController.shared.isShowing {
            fireDueTemporaryReminders()
        }
        guard !AlarmPopupController.shared.isShowing else { return }

        let due = AlarmStore.shared.takeDueAlarms()
        for alarm in due {
            present(alarm)
        }
    }

    private func fireDueTemporaryReminders() {
        guard !temporaryReminders.isEmpty else { return }
        let now = Date()
        var due: [Alarm] = []
        temporaryReminders.removeAll { reminder in
            guard reminder.fireDate <= now else { return false }
            // 迟到太久（系统睡眠 / 弹窗排队）就不再补弹，避免突然冒出旧提醒
            guard now.timeIntervalSince(reminder.fireDate) <= 10 * 60 else { return true }
            due.append(reminder.alarm)
            return true
        }
        for alarm in due {
            present(alarm)
        }
    }

    private func present(_ alarm: Alarm) {
        if AlarmPopupController.shared.isShowing {
            queue.append(alarm)
        } else {
            AlarmPopupController.shared.show(alarm)
        }
    }

    private func showNextIfNeeded() {
        guard let next = queue.first else { return }
        queue.removeFirst()
        AlarmPopupController.shared.show(next)
    }
}
