import AppKit
import Foundation

/// 闹钟调度：每秒检查到点闹钟，弹出右上角弹窗并播放提示音。
@MainActor
final class AlarmCenter {
    static let shared = AlarmCenter()

    private var timer: Timer?
    private var queue: [Alarm] = []
    private var started = false

    private init() {}

    func activate() {
        guard !started else { return }
        started = true

        AlarmPopupController.shared.onDismissed = { [weak self] in
            self?.showNextIfNeeded()
        }

        let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// 供模块里的「试响」按钮使用：立刻弹一次，但不改变闹钟状态。
    /// 如果当前已有弹窗，直接换掉，避免排队造成延迟。
    func testFire(_ alarm: Alarm) {
        if AlarmPopupController.shared.isShowing {
            AlarmPopupController.shared.close(animated: false, notify: false)
        }
        AlarmPopupController.shared.show(alarm)
    }

    private func tick() {
        guard !AlarmPopupController.shared.isShowing else { return }
        let due = AlarmStore.shared.takeDueAlarms()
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
