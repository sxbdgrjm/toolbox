import AppKit
import Foundation

/// 设置页的「显示 / 关闭悬浮窗」：Agent 在跑就发通知；没跑就先把它拉起来再显示。
enum PanelLauncher {
    static let agentBundleID = "local.toolbox.agent"

    static var isAgentRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID).isEmpty
    }

    static func togglePanel() {
        if isAgentRunning {
            post(SharedKeys.togglePanelNotification)
            return
        }

        // Agent 没运行：从同目录 / /Applications / build 里找到并启动，
        // 轮询等它真正跑起来再发“显示”，避免固定等待导致通知丢失。
        launchAgent { success in
            guard success else {
                NSLog("PanelLauncher: ToolboxAgent 启动失败")
                return
            }
            showWhenReady()
        }
    }

    private static func showWhenReady(_ attempt: Int = 0) {
        if isAgentRunning {
            post(SharedKeys.showPanelNotification)
            return
        }
        guard attempt < 20 else {
            NSLog("PanelLauncher: ToolboxAgent 启动超时")
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            showWhenReady(attempt + 1)
        }
    }

    private static func post(_ name: String) {
        DistributedNotificationCenter.default().post(
            name: Notification.Name(name),
            object: nil
        )
    }

    static func ensureAgentRunning() {
        guard !isAgentRunning else { return }
        launchAgent { success in
            if !success { NSLog("PanelLauncher: ToolboxAgent 启动失败") }
        }
    }

    private static func launchAgent(completion: @escaping (Bool) -> Void) {
        let helper = "Contents/Library/Helper/ToolboxAgent.app"
        let candidates = [
            Bundle.main.bundleURL.appendingPathComponent(helper),
            URL(fileURLWithPath: "/Applications/Toolbox.app").appendingPathComponent(helper),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build/Toolbox.app").appendingPathComponent(helper),
            URL(fileURLWithPath: "/Applications/ToolboxAgent.app"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("build/ToolboxAgent.app"),
        ]

        guard let url = candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            NSLog("PanelLauncher: ToolboxAgent.app not found")
            completion(false)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            if let error {
                NSLog("PanelLauncher launch failed: \(error)")
                completion(false)
                return
            }
            completion(app != nil)
        }
    }
}
