import AppKit
import Foundation

/// 重启整个工具箱：结束设置 App 与 Agent，等待它们真正退出后再启动外层 Toolbox.app；
/// 只有确认新实例已启动才退出当前进程，任何一步失败都保留当前进程并提示。
enum AppRestart {
    static let settingsBundleID = "local.toolbox.main"
    static let agentBundleID = "local.toolbox.agent"
    /// 等待其他进程退出的上限（超时后强制结束）。
    static let terminateTimeout: TimeInterval = 5
    /// 等待新实例出现的上限。
    static let launchTimeout: TimeInterval = 8

    /// - Returns: true 表示新实例已启动、当前进程即将退出；false 表示重启失败、当前进程保留。
    @discardableResult
    static func restartHost() -> Bool {
        let selfPID = getpid()
        let others = runningOthers(excluding: selfPID)
        for app in others where !app.isTerminated {
            app.terminate()
        }
        if !waitForExit(of: others, timeout: terminateTimeout) {
            // 礼貌退出无效时强制结束，避免新旧实例同时运行。
            for app in others where !app.isTerminated {
                app.forceTerminate()
            }
            if !waitForExit(of: others, timeout: 2) {
                presentFailure(L10n.t("其他 Toolbox 进程未能按时退出，已取消重启。"))
                return false
            }
        }

        let appURL = HostPaths.appBundle
        let before = Set(runningApplications(settingsBundleID).map(\.processIdentifier))
        var launchError: String?
        if !launch(appURL, error: &launchError) {
            presentFailure(L10n.format("启动新版 Toolbox 失败：%@。", launchError ?? L10n.t("未知错误")))
            return false
        }
        let excluded = before.union([selfPID])
        guard waitForNewInstance(of: settingsBundleID, excluding: excluded, timeout: launchTimeout) else {
            presentFailure(L10n.t("没有检测到新的 Toolbox 进程，已取消重启。"))
            return false
        }
        // 新实例已确认启动，再结束当前进程。
        DispatchQueue.main.async {
            NSApp.terminate(nil)
        }
        return true
    }

    // MARK: - 进程等待

    private static func runningApplications(_ bundleID: String) -> [NSRunningApplication] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
    }

    private static func runningOthers(excluding selfPID: pid_t) -> [NSRunningApplication] {
        (runningApplications(settingsBundleID) + runningApplications(agentBundleID))
            .filter { $0.processIdentifier != selfPID }
    }

    private static func waitForExit(of apps: [NSRunningApplication], timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if apps.allSatisfy({ $0.isTerminated || kill($0.processIdentifier, 0) != 0 }) {
                return true
            }
            pump(0.1)
        }
        return apps.allSatisfy({ $0.isTerminated || kill($0.processIdentifier, 0) != 0 })
    }

    private static func waitForNewInstance(
        of bundleID: String,
        excluding excluded: Set<pid_t>,
        timeout: TimeInterval
    ) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let fresh = runningApplications(bundleID).contains { app in
                !excluded.contains(app.processIdentifier) && !app.isTerminated && kill(app.processIdentifier, 0) == 0
            }
            if fresh { return true }
            pump(0.1)
        }
        return runningApplications(bundleID).contains { app in
            !excluded.contains(app.processIdentifier) && !app.isTerminated && kill(app.processIdentifier, 0) == 0
        }
    }

    /// 等待期间若在主线程则泵一下 RunLoop，避免重启操作把界面完全卡死。
    private static func pump(_ interval: TimeInterval) {
        if Thread.isMainThread {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(interval))
        } else {
            Thread.sleep(forTimeInterval: interval)
        }
    }

    // MARK: - 启动

    private static func launch(_ appURL: URL, error: inout String?) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", appURL.path]
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run()
        } catch let launchError {
            error = launchError.localizedDescription
            return false
        }
        if finished.wait(timeout: .now() + 8) == .timedOut {
            process.terminate()
            error = L10n.t("open 超时")
            return false
        }
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            error = output.isEmpty ? L10n.format("open 退出码 %@", String(process.terminationStatus)) : output
            return false
        }
        return true
    }

    private static func presentFailure(_ message: String) {
        AppLog.error("Restart", "重启失败")
        let show = {
            let alert = NSAlert()
            alert.messageText = L10n.t("重启失败")
            alert.informativeText = L10n.format("%@\n当前窗口保持打开，可手动退出后重新打开 Toolbox。", message)
            alert.addButton(withTitle: "好")
            alert.alertStyle = .warning
            alert.runModal()
        }
        if Thread.isMainThread {
            show()
        } else {
            DispatchQueue.main.async(execute: show)
        }
    }
}
