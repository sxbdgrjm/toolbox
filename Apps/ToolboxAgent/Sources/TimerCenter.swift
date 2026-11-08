import Foundation

/// 计时器模块的全局状态：秒表和倒计时可以独立运行，面板收起后继续计时。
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
    @Published private(set) var tick = Date()

    // 秒表
    @Published private(set) var stopwatchRunning = false
    @Published private(set) var stopwatchAccumulated: TimeInterval = 0
    @Published private(set) var laps: [TimeInterval] = []
    private var stopwatchStartedAt: Date?

    // 倒计时
    @Published private(set) var countdownRunning = false
    @Published private(set) var countdownConfigured: TimeInterval = 300
    @Published private(set) var countdownRemaining: TimeInterval = 300
    private var countdownEndDate: Date?

    private var ticker: Timer?
    private var countdownFinishedHandled = false

    // MARK: - 读取

    var stopwatchElapsed: TimeInterval {
        guard stopwatchRunning, let startedAt = stopwatchStartedAt else {
            return stopwatchAccumulated
        }
        return stopwatchAccumulated + Date().timeIntervalSince(startedAt)
    }

    var countdownRemainingValue: TimeInterval {
        guard countdownRunning, let end = countdownEndDate else {
            return countdownRemaining
        }
        return max(0, end.timeIntervalSinceNow)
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
        startTickerIfNeeded()
        tick = Date()
    }

    // MARK: 秒表

    private func toggleStopwatch() {
        if stopwatchRunning {
            stopwatchAccumulated = stopwatchElapsed
            stopwatchStartedAt = nil
            stopwatchRunning = false
        } else {
            stopwatchStartedAt = Date()
            stopwatchRunning = true
        }
        startTickerIfNeeded()
        stopTickerIfIdle()
    }

    func resetStopwatch() {
        stopwatchRunning = false
        stopwatchStartedAt = nil
        stopwatchAccumulated = 0
        laps = []
        stopTickerIfIdle()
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
            countdownEndDate = nil
            countdownRunning = false
        } else {
            if countdownRemaining <= 0 {
                countdownRemaining = countdownConfigured
                countdownFinishedHandled = false
            }
            countdownEndDate = Date().addingTimeInterval(countdownRemaining)
            countdownRunning = true
        }
        startTickerIfNeeded()
        stopTickerIfIdle()
    }

    func resetCountdown() {
        countdownRunning = false
        countdownEndDate = nil
        countdownRemaining = countdownConfigured
        countdownFinishedHandled = false
        stopTickerIfIdle()
        tick = Date()
    }

    // MARK: - 计时循环

    private func startTickerIfNeeded() {
        guard ticker == nil else { return }
        guard stopwatchRunning || countdownRunning else { return }

        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tickTimer()
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTickerIfIdle() {
        guard !stopwatchRunning, !countdownRunning else { return }
        ticker?.invalidate()
        ticker = nil
    }

    private func tickTimer() {
        tick = Date()

        if countdownRunning, let end = countdownEndDate, end.timeIntervalSinceNow <= 0 {
            countdownRunning = false
            countdownEndDate = nil
            countdownRemaining = 0
            tick = Date()
            notifyCountdownFinished()
        }

        stopTickerIfIdle()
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

        Task { @MainActor in
            AlarmPopupController.shared.show(alarm)
        }
    }
}
