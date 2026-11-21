import AppKit
import Foundation

/// 计时器模块的全局状态：秒表和倒计时可以独立运行，面板收起后继续计时。
///
/// 计时全部基于 `ProcessInfo.processInfo.systemUptime`（单调时钟）：
/// 用户调整系统时间不会让秒表 / 倒计时跳变；对外展示 API 与之前保持一致。
/// 倒计时结束时间（wall clock）和秒表累计会写入共享 UserDefaults，App 重启后恢复。
final class TimerCenter: ObservableObject {
    static let shared = TimerCenter()

    enum Mode: String, CaseIterable, Identifiable {
        case stopwatch
        case countdown

        var id: String { rawValue }

        var title: String {
            switch self {
            case .stopwatch: return "秒表"
            case .countdown: return "倒计时"
            }
        }
    }

    @Published var mode: Mode = .stopwatch
    /// 只用于驱动 SwiftUI 刷新；真实计时走单调时钟。
    @Published private(set) var tick = Date()

    // 秒表
    @Published private(set) var stopwatchRunning = false
    @Published private(set) var stopwatchAccumulated: TimeInterval = 0
    @Published private(set) var laps: [TimeInterval] = []
    /// 运行中这一段的单调时钟起点（systemUptime），暂停时置 nil。
    private var stopwatchStartUptime: TimeInterval?
    /// 运行中这一段的 wall clock 起点，仅用于持久化 / 展示辅助。
    private var stopwatchStartedAtDate: Date?

    // 倒计时
    @Published private(set) var countdownRunning = false
    @Published private(set) var countdownConfigured: TimeInterval = 300
    @Published private(set) var countdownRemaining: TimeInterval = 300
    /// 运行中的单调时钟终点，不受系统时间调整影响。
    private var countdownEndUptime: TimeInterval?
    /// 运行中的 wall clock 终点，写入 UserDefaults，用于重启后恢复剩余时间。
    private var countdownEndDate: Date?

    private var ticker: Timer?
    private var tickerInterval: TimeInterval = 0
    private var countdownFinishedHandled = false
    private var lastPersistUptime: TimeInterval = 0
    private var terminateObserver: NSObjectProtocol?

    /// 秒表需要 0.1s 刷新；倒计时最后 1 分钟也按 0.1s 刷新，更长时 1Hz 即可。
    private static let fastTickInterval: TimeInterval = 0.1
    private static let slowTickInterval: TimeInterval = 1.0

    // MARK: - 持久化

    /// 统一挂在共享 suite `local.toolbox.state` 下，key 前缀 timer.。
    private enum DefaultsKey {
        static let stopwatchAccumulated = "timer.stopwatch.accumulated"
        static let stopwatchStartedAt = "timer.stopwatch.startedAt"
        static let stopwatchRunning = "timer.stopwatch.running"
        static let countdownEndDate = "timer.countdown.endDate"
        static let countdownRemaining = "timer.countdown.remaining"
        static let countdownConfigured = "timer.countdown.configured"
    }

    private static let defaults = UserDefaults(suiteName: SharedKeys.suiteName)

    private init() {
        restorePersistedState()
        // 正常退出前再落一次盘，避免丢最后一次状态。
        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.persistState()
        }
        refreshTicker()
    }

    deinit {
        if let terminateObserver {
            NotificationCenter.default.removeObserver(terminateObserver)
        }
        ticker?.invalidate()
    }

    private static var uptime: TimeInterval {
        ProcessInfo.processInfo.systemUptime
    }

    private func restorePersistedState() {
        guard let defaults = Self.defaults else { return }

        // 倒计时总时长 / 暂停态剩余时间
        if let configured = defaults.number(forKey: DefaultsKey.countdownConfigured), configured > 0 {
            countdownConfigured = min(max(configured, 60), 10 * 60 * 60)
        }
        if let remaining = defaults.number(forKey: DefaultsKey.countdownRemaining) {
            countdownRemaining = min(max(remaining, 0), countdownConfigured)
        }

        // 倒计时结束时间：重启后按 wall clock 恢复剩余时间，已过期直接清零进入结束态
        if let endStamp = defaults.number(forKey: DefaultsKey.countdownEndDate), endStamp > 0 {
            let endDate = Date(timeIntervalSince1970: endStamp)
            let remaining = endDate.timeIntervalSinceNow
            if remaining > 0 {
                countdownEndDate = endDate
                countdownEndUptime = Self.uptime + remaining
                countdownRemaining = min(remaining, countdownConfigured)
                countdownRunning = true
                countdownFinishedHandled = false
            } else {
                countdownEndDate = nil
                countdownEndUptime = nil
                countdownRemaining = 0
                countdownRunning = false
                countdownFinishedHandled = true
                defaults.removeObject(forKey: DefaultsKey.countdownEndDate)
            }
        }

        // 秒表：恢复累计秒数；重启期间不计入，运行中的状态从启动时刻重新起算
        if let accumulated = defaults.number(forKey: DefaultsKey.stopwatchAccumulated), accumulated > 0 {
            stopwatchAccumulated = accumulated
        }
        if defaults.boolean(forKey: DefaultsKey.stopwatchRunning) ?? false {
            let now = Self.uptime
            stopwatchStartUptime = now
            stopwatchStartedAtDate = Date()
            stopwatchRunning = true
            lastPersistUptime = now
        }
    }

    /// 把当前状态写入共享 UserDefaults（倒计时运行态存 wall clock 结束时间，暂停态存剩余秒数）。
    private func persistState() {
        guard let defaults = Self.defaults else { return }

        defaults.set(stopwatchElapsed, forKey: DefaultsKey.stopwatchAccumulated)
        defaults.set(stopwatchRunning, forKey: DefaultsKey.stopwatchRunning)
        if stopwatchRunning, let startedAt = stopwatchStartedAtDate {
            defaults.set(startedAt.timeIntervalSince1970, forKey: DefaultsKey.stopwatchStartedAt)
        } else {
            defaults.removeObject(forKey: DefaultsKey.stopwatchStartedAt)
        }

        defaults.set(countdownConfigured, forKey: DefaultsKey.countdownConfigured)
        if countdownRunning, let endDate = countdownEndDate {
            defaults.set(endDate.timeIntervalSince1970, forKey: DefaultsKey.countdownEndDate)
        } else {
            defaults.removeObject(forKey: DefaultsKey.countdownEndDate)
            defaults.set(countdownRemaining, forKey: DefaultsKey.countdownRemaining)
        }

        lastPersistUptime = Self.uptime
    }

    // MARK: - 读取

    var stopwatchElapsed: TimeInterval {
        guard stopwatchRunning, let startedAt = stopwatchStartUptime else {
            return stopwatchAccumulated
        }
        return stopwatchAccumulated + max(0, Self.uptime - startedAt)
    }

    var countdownRemainingValue: TimeInterval {
        guard countdownRunning, let end = countdownEndUptime else {
            return countdownRemaining
        }
        return max(0, end - Self.uptime)
    }

    var activeRunning: Bool {
        mode == .stopwatch ? stopwatchRunning : countdownRunning
    }

    var countdownProgress: Double {
        guard countdownConfigured > 0 else { return 0 }
        return min(max(countdownRemainingValue / countdownConfigured, 0), 1)
    }

    var stopwatchText: String {
        Self.format(stopwatchElapsed, tenths: true)
    }

    var countdownText: String {
        Self.format(countdownRemainingValue, tenths: countdownRemainingValue < 10)
    }

    var countdownTotalText: String {
        Self.format(countdownConfigured, tenths: false)
    }

    static func format(_ value: TimeInterval, tenths: Bool) -> String {
        let total = max(0, value)
        let hours = Int(total) / 3600
        let minutes = (Int(total) % 3600) / 60
        let seconds = Int(total) % 60
        let tenth = Int((total - floor(total)) * 10)

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        if tenths {
            return String(format: "%02d:%02d.%d", minutes, seconds, tenth)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    // MARK: - 操作

    func selectMode(_ mode: Mode) {
        self.mode = mode
    }

    func toggleActive() {
        switch mode {
        case .stopwatch: toggleStopwatch()
        case .countdown: toggleCountdown()
        }
    }

    func resetActive() {
        switch mode {
        case .stopwatch: resetStopwatch()
        case .countdown: resetCountdown()
        }
    }

    func setCountdown(minutes: Int) {
        let seconds = TimeInterval(min(max(minutes, 1), 600) * 60)
        countdownConfigured = seconds
        if !countdownRunning {
            countdownRemaining = seconds
            countdownFinishedHandled = false
        }
        persistState()
        refreshTicker()
        tick = Date()
    }

    // MARK: 秒表

    private func toggleStopwatch() {
        if stopwatchRunning {
            stopwatchAccumulated = stopwatchElapsed
            stopwatchStartUptime = nil
            stopwatchStartedAtDate = nil
            stopwatchRunning = false
        } else {
            let now = Self.uptime
            stopwatchStartUptime = now
            stopwatchStartedAtDate = Date()
            stopwatchRunning = true
            lastPersistUptime = now
        }
        persistState()
        refreshTicker()
        tick = Date()
    }

    func resetStopwatch() {
        stopwatchRunning = false
        stopwatchStartUptime = nil
        stopwatchStartedAtDate = nil
        stopwatchAccumulated = 0
        laps = []
        persistState()
        refreshTicker()
        tick = Date()
    }

    func recordLap() {
        guard mode == .stopwatch, stopwatchRunning else { return }
        laps.append(stopwatchElapsed)
        tick = Date()
    }

    // MARK: 倒计时

    private func toggleCountdown() {
        if countdownRunning {
            countdownRemaining = countdownRemainingValue
            countdownEndUptime = nil
            countdownEndDate = nil
            countdownRunning = false
        } else {
            if countdownRemaining <= 0 {
                countdownRemaining = countdownConfigured
                countdownFinishedHandled = false
            }
            let now = Self.uptime
            countdownEndUptime = now + countdownRemaining
            countdownEndDate = Date().addingTimeInterval(countdownRemaining)
            countdownRunning = true
        }
        persistState()
        refreshTicker()
        tick = Date()
    }

    func resetCountdown() {
        countdownRunning = false
        countdownEndUptime = nil
        countdownEndDate = nil
        countdownRemaining = countdownConfigured
        countdownFinishedHandled = false
        persistState()
        refreshTicker()
        tick = Date()
    }

    // MARK: - 计时循环（按需 tick）

    /// 需要的刷新间隔：秒表 / 倒计时最后 1 分钟 0.1s，倒计时剩余 >60s 时 1Hz，全部停止时 nil。
    private var desiredTickInterval: TimeInterval? {
        if stopwatchRunning { return Self.fastTickInterval }
        guard countdownRunning else { return nil }
        return countdownRemainingValue > 60 ? Self.slowTickInterval : Self.fastTickInterval
    }

    private func refreshTicker() {
        guard let interval = desiredTickInterval else {
            ticker?.invalidate()
            ticker = nil
            tickerInterval = 0
            return
        }
        if ticker != nil, abs(tickerInterval - interval) < 0.0001 {
            return
        }

        ticker?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            self?.tickTimer()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
        tickerInterval = interval
    }

    private func tickTimer() {
        let now = Self.uptime
        tick = Date()

        if countdownRunning, let end = countdownEndUptime, now >= end {
            finishCountdown()
            return
        }

        // 秒表运行中每秒落一次盘，异常退出最多丢约 1 秒。
        if stopwatchRunning, now - lastPersistUptime >= 1 {
            persistState()
        }

        // 倒计时跨过 60 秒门槛时切换到 0.1s 刷新。
        refreshTicker()
    }

    private func finishCountdown() {
        countdownRunning = false
        countdownEndUptime = nil
        countdownEndDate = nil
        countdownRemaining = 0
        countdownFinishedHandled = false
        tick = Date()
        persistState()
        refreshTicker()
        notifyCountdownFinished()
    }

    private func notifyCountdownFinished() {
        guard !countdownFinishedHandled else { return }
        countdownFinishedHandled = true

        var alarm = Alarm(
            title: "计时结束",
            content: "\(countdownTotalText) 倒计时完成",
            mode: .countdown,
            countdownSeconds: 0
        )
        alarm.background = AlarmBackground(kind: .gradient, topHex: "10B981", bottomHex: "0E7490")
        alarm.soundPreset = "Glass"
        alarm.soundMode = .loop
        alarm.popupDuration = 10

        // 系统通知兜底：用户在其他 App / 专注模式时也能收到
        AlarmNotificationScheduler.shared.fireNow(for: alarm)

        Task { @MainActor in
            AlarmPopupController.shared.show(alarm)
        }
    }
}
