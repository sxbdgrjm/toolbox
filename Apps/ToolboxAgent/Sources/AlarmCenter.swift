import AppKit
import Combine
import Foundation
import UserNotifications

// MARK: - 系统通知

/// 本地通知调度：与屏幕右上角的弹窗并存，作为 Agent 不在前台时的提醒兜底。
///
/// - 闹钟新增 / 更新 / 启用后，按剩余时间用 `UNTimeIntervalNotificationTrigger` 排一条通知；
/// - 删除 / 关闭后取消对应通知；
/// - 每次同步都会向 `UNUserNotificationCenter` 查询待发通知并对账（不依赖内存集合），
///   因此重启后也能取消上一进程遗留的、已被删除 / 关闭 / 导入替换掉的通知；
/// - 通知标题、正文用闹钟标题、内容，声音使用系统默认；
/// - 「稍后提醒」用一次性的临时通知，不写进 `AlarmStore`（由 `AlarmCenter` 持久化临时项）。
///
/// 授权被拒或排定失败只记录日志，不弹错误、不打断用户操作（面板弹窗始终保留）。
final class AlarmNotificationScheduler {
    static let shared = AlarmNotificationScheduler()

    /// 本模块通知的 identifier 命名空间（兼容旧版无前缀的裸 UUID）。
    static let alarmIdentifierPrefix = "alarm."
    /// 稍后提醒通知的 identifier 前缀，避免和真实闹钟混淆。
    static let snoozeIdentifierPrefix = "snooze."
    /// 计时器结束的一次性通知前缀。
    static let timerIdentifierPrefix = "timer."

    private let center = UNUserNotificationCenter.current()
    private let lock = NSLock()
    /// 串行化「查待发 → 差量取消」的对账，避免并发 sync 互相覆盖。
    private let syncQueue = DispatchQueue(label: "local.toolbox.alarm-notification-sync")
    /// C26-09：每次 sync 代次递增；异步回调只在代次仍是当前时执行差异取消。
    private var syncGeneration = 0
    private var loggedFailure = false

    private init() {}

    // MARK: 标识与纯函数（可单测）

    static func alarmNotificationIdentifier(for id: UUID) -> String {
        alarmIdentifierPrefix + id.uuidString
    }

    /// 是否为「真实闹钟」命名空间：`alarm.<uuid>` 或旧版裸 uuid。不包含 snooze / timer。
    static func isOwnAlarmIdentifier(_ identifier: String) -> Bool {
        if identifier.hasPrefix(alarmIdentifierPrefix) { return true }
        return UUID(uuidString: identifier) != nil
    }

    /// 把本模块通知标识解析回闹钟 id（兼容 `alarm.<uuid>`、旧版裸 uuid、`snooze.<uuid>`）。
    static func alarmID(fromIdentifier identifier: String) -> UUID? {
        if identifier.hasPrefix(alarmIdentifierPrefix) {
            return UUID(uuidString: String(identifier.dropFirst(alarmIdentifierPrefix.count)))
        }
        if identifier.hasPrefix(snoozeIdentifierPrefix) {
            return UUID(uuidString: String(identifier.dropFirst(snoozeIdentifierPrefix.count)))
        }
        return UUID(uuidString: identifier)
    }

    /// 待发列表里属于本模块、但已不在期望集合中的标识（差量取消用）。
    static func stalePendingIdentifiers(pending: [String], desired: Set<String>) -> Set<String> {
        Set(pending.filter { isOwnAlarmIdentifier($0) }).subtracting(desired)
    }

    static func snoozeIdentifier(for sourceAlarmID: UUID) -> String {
        snoozeIdentifierPrefix + sourceAlarmID.uuidString
    }

    // MARK: 授权

    /// App 启动时请求授权；失败 / 被拒绝只记录日志。
    func requestAuthorizationIfNeeded() {
        center.getNotificationSettings { [weak self] settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                self?.center.requestAuthorization(options: [.alert, .sound]) { granted, error in
                    if let error {
                        NSLog("AlarmCenter: 请求系统通知授权失败（仅使用面板弹窗，code=%ld）", (error as NSError).code)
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
    ///
    /// 待发集合改为通过 `getPendingNotificationRequests` 获取并按本模块命名空间筛选，
    /// 不再相信「当前进程内存里排过什么」——这样重启后也能取消上一进程遗留的通知。
    ///
    /// - Parameter snoozeFireDates: 传入时同时对 `snooze.*` 通知做对账（AlarmCenter 启动 / 清理临时项时用）；
    ///   AlarmStore 的日常同步传 nil，不触碰稍后提醒。
    func sync(with alarms: [Alarm], snoozeFireDates: [UUID: Date]? = nil) {
        let requests = Self.requests(for: alarms)
        let desired = Set(requests.map(\.identifier))
        let activeAlarmIDs = Set(alarms.map(\.id))
        let now = Date()

        // C26-09：desired 快照、add、pending 对账全部在同一串行队列里按代次执行；
        // 旧一次 getPending 回调若晚到，会因代次过期被丢弃，不会误删新一次加的通知。
        syncQueue.async { [weak self] in
            guard let self else { return }
            self.syncGeneration += 1
            let generation = self.syncGeneration
            for request in requests {
                self.add(request)
            }
            self.center.getPendingNotificationRequests { pending in
                self.syncQueue.async {
                    guard self.syncGeneration == generation else { return }
                    let pendingIdentifiers = pending.map(\.identifier)
                    var stale = Self.stalePendingIdentifiers(pending: pendingIdentifiers, desired: desired)
                    if let snoozeFireDates {
                        let desiredSnooze = Set(
                            snoozeFireDates
                                .filter { $0.value > now }
                                .keys
                                .map(Self.snoozeIdentifier(for:))
                        )
                        let pendingSnooze = pendingIdentifiers.filter { $0.hasPrefix(Self.snoozeIdentifierPrefix) }
                        stale.formUnion(Set(pendingSnooze).subtracting(desiredSnooze))
                    }
                    if !stale.isEmpty {
                        self.center.removePendingNotificationRequests(withIdentifiers: Array(stale))
                    }
                }
            }
            self.center.getDeliveredNotifications { delivered in
                self.syncQueue.async {
                    guard self.syncGeneration == generation else { return }
                    let staleDelivered = delivered.map(\.request.identifier).filter { identifier in
                        guard Self.isOwnAlarmIdentifier(identifier),
                              let id = Self.alarmID(fromIdentifier: identifier)
                        else { return false }
                        return !activeAlarmIDs.contains(id)
                    }
                    if !staleDelivered.isEmpty {
                        self.center.removeDeliveredNotifications(withIdentifiers: staleDelivered)
                    }
                }
            }
        }
    }

    /// 立即触发一条系统通知（计时器结束等场景兜底）。
    func fireNow(for alarm: Alarm) {
        let request = UNNotificationRequest(
            identifier: Self.timerIdentifierPrefix + UUID().uuidString,
            content: Self.content(for: alarm),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        )
        add(request)
    }

    /// 「稍后提醒」：一次性临时通知，触发时间 = 指定的绝对时间。
    func scheduleSnooze(for alarm: Alarm, sourceAlarmID: UUID, fireDate: Date) {
        let interval = fireDate.timeIntervalSinceNow
        guard interval > 0 else { return }
        let request = UNNotificationRequest(
            identifier: Self.snoozeIdentifier(for: sourceAlarmID),
            content: Self.content(for: alarm),
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(interval, 1), repeats: false)
        )
        add(request)
    }

    /// 兼容旧调用：按分钟数排稍后提醒（identifier 用 alarm.id）。
    func scheduleSnooze(for alarm: Alarm, minutes: Int) {
        let interval = max(TimeInterval(minutes * 60), 1)
        scheduleSnooze(for: alarm, sourceAlarmID: alarm.id, fireDate: Date().addingTimeInterval(interval))
    }

    /// 取消某个来源闹钟尚未触发的稍后提醒通知。
    func cancelSnooze(for sourceAlarmID: UUID) {
        center.removePendingNotificationRequests(withIdentifiers: [Self.snoozeIdentifier(for: sourceAlarmID)])
    }

    /// 撤回某个闹钟 / 稍后提醒在通知中心里已投递的通知（弹窗显示前调用，避免同一提醒出现两条）。
    func withdrawDelivered(forAlarmID id: UUID) {
        let identifiers = [
            Self.alarmNotificationIdentifier(for: id),
            id.uuidString, // 旧版无前缀 identifier
            Self.snoozeIdentifier(for: id),
        ]
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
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
                    identifier: alarmNotificationIdentifier(for: alarm.id),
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
            NSLog("AlarmCenter: 排定系统通知失败（仅使用面板弹窗，code=%ld）", (error as NSError).code)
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

/// 闹钟调度：按最近一次触发时间单次唤醒，弹出右上角弹窗并播放提示音，同时维护系统通知。
/// 没有待触发的闹钟 / 稍后提醒时定时器会停掉，不再每 0.5 秒空转。
@MainActor
final class AlarmCenter {
    static let shared = AlarmCenter()

    /// 稍后提醒的临时项：持久化到共享 UserDefaults，重启后恢复并继续弹窗 / 通知。
    private struct TemporaryReminder: Codable {
        /// 来源闹钟 id；试响（未保存的闹钟）为 nil。
        var sourceAlarmID: UUID?
        var alarm: Alarm
        var fireDate: Date
    }

    private struct QueuedAlarm {
        enum Kind {
            case real(autoDisabled: Bool)
            case temporary(sourceAlarmID: UUID?)
            /// 计时器结束的提醒：没有对应的 AlarmStore 条目，但同样要排队、不能覆盖真实闹钟。
            case timer
            case test

            var isTest: Bool {
                if case .test = self { return true }
                return false
            }
        }

        var alarm: Alarm
        var kind: Kind
    }

    private static let temporaryRemindersKey = "alarm.temporaryReminders"
    private static let temporaryReminderGrace: TimeInterval = 10 * 60
    private static let defaults = UserDefaults(suiteName: SharedKeys.suiteName)

    private var tickTimer: Timer?
    private var storeCancellable: AnyCancellable?
    private var queue: [QueuedAlarm] = []
    private var temporaryReminders: [TemporaryReminder] = []
    private var started = false

    private init() {}

    deinit {
        tickTimer?.invalidate()
    }

    func activate() {
        guard !started else { return }
        started = true

        AlarmPopupController.shared.onDismissed = { [weak self] in
            self?.showNextIfNeeded()
        }
        AlarmPopupController.shared.onSnooze = { [weak self] alarm, minutes in
            self?.snooze(alarm, minutes: minutes)
        }

        restoreTemporaryReminders()

        // 闹钟列表变化（增删改、导入 load、到点推进）时重排下一次唤醒，并清理已删除 / 已关闭的队列项。
        storeCancellable = AlarmStore.shared.$alarms.sink { [weak self] alarms in
            Task { @MainActor in
                self?.handleStoreChange(alarms)
            }
        }

        // 系统通知：启动时请求授权（失败只记录日志），并把已有闹钟 / 稍后提醒对齐到通知中心
        AlarmNotificationScheduler.shared.requestAuthorizationIfNeeded()
        rescheduleNotifications()

        // 预热计时器：重启前没结束的倒计时 / 秒表在启动时立即恢复，到点弹窗不依赖面板是否打开
        _ = TimerCenter.shared

        scheduleNextTick()
    }

    /// 按 AlarmStore 当前数据重新对齐系统通知（启动时兜底；导入后由 ExportService 显式调用）。
    /// 无参同步方法，保持现有调用兼容；内部会查询待发 / 已投递通知完成对账。
    func rescheduleNotifications() {
        let now = Date()
        var snoozeFireDates: [UUID: Date] = [:]
        for reminder in temporaryReminders where reminder.fireDate > now {
            snoozeFireDates[reminder.alarm.id] = reminder.fireDate
        }
        AlarmNotificationScheduler.shared.sync(
            with: AlarmStore.shared.alarms,
            snoozeFireDates: snoozeFireDates
        )
    }

    /// 供模块里的「试响」按钮使用：立刻弹一次，但不改变闹钟状态。
    /// 正在展示真实提醒（或队列里已有真实提醒）时只排队，绝不替换未处理的真实提醒。
    func testFire(_ alarm: Alarm) {
        let popup = AlarmPopupController.shared
        let item = QueuedAlarm(alarm: alarm, kind: .test)
        if (popup.isShowing && !popup.isShowingTest) || !queue.isEmpty {
            queue.append(item)
            return
        }
        popup.show(alarm, isTest: true)
    }

    /// 计时器结束：与真实闹钟共用弹窗队列，不覆盖正在展示的真实提醒，也不会被之后的试响覆盖。
    func presentTimerFinished(_ alarm: Alarm) {
        present(alarm, kind: .timer)
        scheduleNextTick()
    }

    /// 稍后提醒：用同一个闹钟的标题 / 内容创建一次性临时提醒（不写进 AlarmStore）。
    /// 临时项会持久化，到点后复用现有弹窗，并在系统通知中心排一条本地通知。
    func snooze(_ alarm: Alarm, minutes: Int = 10) {
        let clamped = AlarmLimits.clamped(minutes, to: AlarmLimits.snoozeMinutes)
        let fireDate = Date().addingTimeInterval(TimeInterval(clamped * 60))

        var reminder = alarm
        reminder.isEnabled = true
        reminder.fireDate = fireDate
        reminder.lastFiredAt = nil

        // 只有来源闹钟仍然存在时才关联；试响（尚未保存的闹钟）记为独立临时项。
        let sourceID: UUID? = AlarmStore.shared.alarms.contains { $0.id == alarm.id } ? alarm.id : nil
        temporaryReminders.removeAll { $0.alarm.id == alarm.id }
        temporaryReminders.append(TemporaryReminder(sourceAlarmID: sourceID, alarm: reminder, fireDate: fireDate))
        persistTemporaryReminders()

        AlarmNotificationScheduler.shared.scheduleSnooze(
            for: reminder,
            sourceAlarmID: alarm.id,
            fireDate: fireDate
        )
        scheduleNextTick()
        // 日志只记录 id / 时长，不打印闹钟标题等用户内容。
        NSLog("AlarmCenter: 稍后提醒已排定（分钟=%d, id=%@）", clamped, alarm.id.uuidString)
    }

    // MARK: - 调度循环

    /// 下一次需要处理的时间点：最近的启用闹钟 fireDate 或稍后提醒 fireDate；没有则停掉定时器。
    private func scheduleNextTick() {
        tickTimer?.invalidate()
        tickTimer = nil

        let now = Date()
        var next: Date?
        for alarm in AlarmStore.shared.alarms where alarm.isEnabled {
            if let fireDate = alarm.fireDate {
                next = next.map { min($0, fireDate) } ?? fireDate
            }
        }
        for reminder in temporaryReminders {
            next = next.map { min($0, reminder.fireDate) } ?? reminder.fireDate
        }
        guard let next else { return }

        // 已到点但还没处理的（例如启动时恢复的过期项）尽快跑一次 tick。
        let delay = max(next.timeIntervalSince(now), 0.05)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func tick() {
        let now = Date()
        let popup = AlarmPopupController.shared

        // 试响只是预览：一旦有真实到点提醒 / 排队项，立刻收起试响，把窗口还给真实提醒。
        if popup.isShowingTest {
            guard hasPendingRealWork(now: now) else {
                scheduleNextTick()
                return
            }
            popup.discardTestPopup()
        }

        if !popup.isShowing {
            showNextIfNeeded()
        }

        // 到点项即使当前有弹窗也要推进状态并排队，避免同一提醒被系统通知 / 定时器重复触发。
        fireDueTemporaryReminders(now: now)
        let due = AlarmStore.shared.takeDueAlarms(now: now)
        for alarm in due {
            let current = AlarmStore.shared.alarms.first { $0.id == alarm.id }
            let autoDisabled = current.map { !$0.isEnabled } ?? false
            present(alarm, kind: .real(autoDisabled: autoDisabled))
        }

        if !popup.isShowing {
            showNextIfNeeded()
        }
        scheduleNextTick()
    }

    private func hasPendingRealWork(now: Date) -> Bool {
        if queue.contains(where: { !$0.kind.isTest }) { return true }
        if temporaryReminders.contains(where: { $0.fireDate <= now }) { return true }
        return AlarmStore.shared.hasDueAlarm(now: now)
    }

    private func fireDueTemporaryReminders(now: Date) {
        guard !temporaryReminders.isEmpty else { return }
        var due: [TemporaryReminder] = []
        var changed = false
        temporaryReminders.removeAll { reminder in
            guard reminder.fireDate <= now else { return false }
            changed = true
            // 迟到太久（系统睡眠 / 弹窗排队）就不再补弹，避免突然冒出旧提醒
            guard now.timeIntervalSince(reminder.fireDate) <= Self.temporaryReminderGrace else {
                AlarmNotificationScheduler.shared.cancelSnooze(for: reminder.alarm.id)
                return true
            }
            due.append(reminder)
            return true
        }
        if changed {
            persistTemporaryReminders()
        }
        for reminder in due {
            // 弹窗即将展示：取消尚未触发的系统通知，稍后展示时会撤回已投递的那条。
            AlarmNotificationScheduler.shared.cancelSnooze(for: reminder.alarm.id)
            present(reminder.alarm, kind: .temporary(sourceAlarmID: reminder.sourceAlarmID))
        }
    }

    private func present(_ alarm: Alarm, kind: QueuedAlarm.Kind) {
        let item = QueuedAlarm(alarm: alarm, kind: kind)
        if AlarmPopupController.shared.isShowing || !queue.isEmpty {
            enqueue(item)
        } else {
            show(item)
        }
    }

    /// 真实提醒优先于试响：插到第一个试响项之前。
    private func enqueue(_ item: QueuedAlarm) {
        if item.kind.isTest {
            queue.append(item)
        } else if let index = queue.firstIndex(where: { $0.kind.isTest }) {
            queue.insert(item, at: index)
        } else {
            queue.append(item)
        }
    }

    private func show(_ item: QueuedAlarm) {
        switch item.kind {
        case .test:
            AlarmPopupController.shared.show(item.alarm, isTest: true)
        case .real, .temporary, .timer:
            // 弹窗即将替代同一提醒的已投递系统通知，先撤回，避免通知中心里再留一条重复提醒。
            AlarmNotificationScheduler.shared.withdrawDelivered(forAlarmID: item.alarm.id)
            AlarmPopupController.shared.show(item.alarm, isTest: false)
        }
    }

    private func showNextIfNeeded() {
        guard !AlarmPopupController.shared.isShowing else { return }
        let alarms = AlarmStore.shared.alarms
        while !queue.isEmpty {
            let next = queue.removeFirst()
            guard isRelevant(next, against: alarms) else { continue }
            show(next)
            return
        }
    }

    // MARK: - 队列 / 临时项对账

    private func handleStoreChange(_ alarms: [Alarm]) {
        pruneQueue(against: alarms)
        pruneTemporaryReminders(against: alarms)
        if !AlarmPopupController.shared.isShowing {
            showNextIfNeeded()
        }
        scheduleNextTick()
    }

    /// 弹出前用 AlarmStore 的最新状态复核：已删除、被用户关闭的闹钟直接丢弃。
    private func isRelevant(_ item: QueuedAlarm, against alarms: [Alarm]) -> Bool {
        switch item.kind {
        case .test:
            return true
        case .timer:
            return true
        case .real(let autoDisabled):
            guard let current = alarms.first(where: { $0.id == item.alarm.id }) else { return false }
            if current.isEnabled { return true }
            // 一次性 / 倒计时闹钟到点后会自动关闭，这是正常触发而非用户关闭。
            return autoDisabled && current.lastFiredAt != nil
        case .temporary(let sourceID):
            guard let sourceID else { return true }
            return alarms.contains { $0.id == sourceID }
        }
    }

    private func pruneQueue(against alarms: [Alarm]) {
        queue.removeAll { !isRelevant($0, against: alarms) }
    }

    /// 来源闹钟被删除时清理它的稍后提醒（含待发 / 已投递通知）。
    private func pruneTemporaryReminders(against alarms: [Alarm]) {
        let before = temporaryReminders.count
        var removedSourceIDs: [UUID] = []
        temporaryReminders.removeAll { reminder in
            guard let sourceID = reminder.sourceAlarmID else { return false }
            let stillExists = alarms.contains { $0.id == sourceID }
            if !stillExists { removedSourceIDs.append(sourceID) }
            return !stillExists
        }
        guard temporaryReminders.count != before else { return }
        persistTemporaryReminders()
        for sourceID in removedSourceIDs {
            AlarmNotificationScheduler.shared.cancelSnooze(for: sourceID)
            AlarmNotificationScheduler.shared.withdrawDelivered(forAlarmID: sourceID)
        }
        rescheduleNotifications()
    }

    // MARK: - 稍后提醒持久化

    private func restoreTemporaryReminders() {
        guard let defaults = Self.defaults,
              let data = defaults.data(forKey: Self.temporaryRemindersKey)
        else { return }
        guard let decoded = try? JSONDecoder().decode([TemporaryReminder].self, from: data) else {
            defaults.removeObject(forKey: Self.temporaryRemindersKey)
            return
        }
        let alarms = AlarmStore.shared.alarms
        var removedSourceIDs: [UUID] = []
        let valid = decoded.filter { reminder in
            guard let sourceID = reminder.sourceAlarmID else { return true }
            let stillExists = alarms.contains { $0.id == sourceID }
            if !stillExists { removedSourceIDs.append(sourceID) }
            return stillExists
        }
        temporaryReminders = valid
        if valid.count != decoded.count {
            persistTemporaryReminders()
        }
        for sourceID in removedSourceIDs {
            AlarmNotificationScheduler.shared.withdrawDelivered(forAlarmID: sourceID)
        }
    }

    private func persistTemporaryReminders() {
        guard let defaults = Self.defaults else { return }
        if temporaryReminders.isEmpty {
            defaults.removeObject(forKey: Self.temporaryRemindersKey)
            return
        }
        if let data = try? JSONEncoder().encode(temporaryReminders) {
            defaults.set(data, forKey: Self.temporaryRemindersKey)
        }
    }
}
