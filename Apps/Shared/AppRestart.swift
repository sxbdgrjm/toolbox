import AppKit
import Foundation

/// 重启整个工具箱：结束设置 App 与 Agent，再由系统重新打开外层 Toolbox.app。
enum AppRestart {
    static let settingsBundleID = "local.toolbox.main"
    static let agentBundleID = "local.toolbox.agent"

    static func restartHost() {
        UserDefaults(suiteName: SharedKeys.suiteName)?.set(false, forKey: SharedKeys.nativePluginRestartPending)
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: settingsBundleID)
            + NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID)
        for app in running where app.processIdentifier != getpid() {
            app.terminate()
        }

        let appURL = HostPaths.appBundle
        let quoted = "'" + appURL.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1.0; /usr/bin/open -n \(quoted)"]
        try? process.run()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            NSApp.terminate(nil)
        }
    }
}
