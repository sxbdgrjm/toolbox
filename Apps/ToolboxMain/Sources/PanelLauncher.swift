import AppKit
import Foundation
import Security

/// 设置页的「显示 / 关闭悬浮窗」：Agent 在跑就发通知；没跑就先把它拉起来再显示。
/// 也是 Agent 解析 / 启动的唯一入口（ToolboxMainApp 的 DataTransferBridge 等直接复用）。
enum PanelLauncher {
    static let agentBundleID = "local.toolbox.agent"

    /// 校验通过且正在运行（bundle id / 签名 / 版本与首选 Agent 一致）。
    static var isAgentRunning: Bool {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: agentBundleID)
        guard !running.isEmpty else { return false }

        let expectedURL = agentAppURL?.resolvingSymlinksInPath().standardizedFileURL
        let expectedVersion = expectedURL
            .flatMap { validatedBundle(at: $0) }
            .flatMap { bundleVersion(of: $0) }

        for app in running {
            guard let url = app.bundleURL,
                  let bundle = validatedBundle(at: url),
                  let version = bundleVersion(of: bundle)
            else { continue }
            if let expectedURL {
                if url.resolvingSymlinksInPath().standardizedFileURL == expectedURL { return true }
                // 路径不同但版本一致：软链 / 相对路径 / 同版本副本，仍视为同一 Agent。
                if let expectedVersion, version == expectedVersion { return true }
                NSLog("PanelLauncher: 忽略版本不匹配的 ToolboxAgent（运行中 \(version)，期望 \(expectedVersion ?? "未知")）")
                AppLog.warning("Launcher", "忽略版本不匹配的 ToolboxAgent（运行中 v\(version)，期望 v\(expectedVersion ?? "未知")）")
                continue
            }
            return true
        }
        return false
    }

    /// 统一的 Agent 解析入口：按固定候选顺序返回第一个通过 bundle id / 签名 / 版本校验的 Agent。
    /// 顺序：宿主内嵌 helper → 同级（开发 build）→ /Applications/Toolbox.app 内嵌 → 旧独立安装 → 当前目录 build。
    static var agentAppURL: URL? {
        for candidate in agentCandidates where validatedBundle(at: candidate) != nil {
            return candidate.standardizedFileURL
        }
        return nil
    }

    private static var agentCandidates: [URL] {
        let helper = "Contents/Library/Helper/ToolboxAgent.app"
        let mainBundle = Bundle.main.bundleURL.standardizedFileURL
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return [
            HostPaths.appBundle.appendingPathComponent(helper),
            mainBundle.deletingLastPathComponent().appendingPathComponent("ToolboxAgent.app"),
            URL(fileURLWithPath: "/Applications/Toolbox.app").appendingPathComponent(helper),
            URL(fileURLWithPath: "/Applications/ToolboxAgent.app"),
            cwd.appendingPathComponent("build/Toolbox.app").appendingPathComponent(helper),
            cwd.appendingPathComponent("build/ToolboxAgent.app"),
        ]
    }

    static func togglePanel() {
        if isAgentRunning {
            post(SharedKeys.togglePanelNotification)
            return
        }

        // Agent 没运行：从同一套候选里找到通过校验的 Agent 启动，
        // 轮询等它真正跑起来再发“显示”，避免固定等待导致通知丢失。
        launchAgent { success in
            guard success else {
                NSLog("PanelLauncher: ToolboxAgent 启动失败")
                AppLog.error("Launcher", "ToolboxAgent 启动失败（切换悬浮窗）")
                return
            }
            DispatchQueue.main.async {
                showWhenReady()
            }
        }
    }

    private static func showWhenReady(_ attempt: Int = 0) {
        if isAgentRunning {
            post(SharedKeys.showPanelNotification)
            return
        }
        guard attempt < 20 else {
            NSLog("PanelLauncher: ToolboxAgent 启动超时")
            AppLog.error("Launcher", "等待 ToolboxAgent 启动超时")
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

    /// 无参便利重载：打开设置时确保 Agent 已启动（不阻塞、不等就绪）。
    static func ensureAgentRunning() {
        guard !isAgentRunning else { return }
        launchAgent { success in
            if !success {
                NSLog("PanelLauncher: ToolboxAgent 启动失败")
                AppLog.error("Launcher", "ToolboxAgent 启动失败（打开设置时）")
            }
        }
    }

    /// 确保 Agent 在运行：已运行立即回调 true；否则启动并轮询到就绪（再等 0.8s 让监听器注册）。
    /// completion 始终在主线程回调。
    static func ensureAgentRunning(
        timeout: TimeInterval = 8,
        completion: @escaping (Bool) -> Void
    ) {
        if isAgentRunning {
            DispatchQueue.main.async { completion(true) }
            return
        }
        guard agentAppURL != nil else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        launchAgent { launched in
            guard launched else {
                DispatchQueue.main.async { completion(false) }
                return
            }
            DispatchQueue.main.async {
                pollAgentStart(deadline: Date().addingTimeInterval(timeout), completion: completion)
            }
        }
    }

    private static func pollAgentStart(deadline: Date, completion: @escaping (Bool) -> Void) {
        if isAgentRunning {
            // 进程注册早于 applicationDidFinishLaunching，等监听器就绪再发请求。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { completion(true) }
            return
        }
        guard Date() < deadline else {
            completion(false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            pollAgentStart(deadline: deadline, completion: completion)
        }
    }

    /// 启动统一解析出的 Agent。仅在通过校验后才会真正打开；`completion` 可能在非主线程回调。
    static func launchAgent(completion: @escaping (Bool) -> Void) {
        guard let url = agentAppURL else {
            NSLog("PanelLauncher: 未找到通过校验的 ToolboxAgent.app")
            AppLog.error("Launcher", "未找到通过校验的 ToolboxAgent.app，请重新安装 Toolbox")
            completion(false)
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            if let error {
                NSLog("PanelLauncher launch failed: \(error)")
                AppLog.error("Launcher", "ToolboxAgent 启动失败：\(error.localizedDescription)")
                completion(false)
                return
            }
            completion(app != nil)
        }
    }

    // MARK: - 校验

    /// 校验候选 Agent：bundle id、可执行文件、版本号、代码签名与指定 requirement。
    /// 说明：项目为 ad-hoc 签名（无 Team ID / 信任锚），因此只能验证签名完整性
    /// 以及签名 identifier 满足 `identifier "local.toolbox.agent"` requirement。
    private static func validatedBundle(at url: URL) -> Bundle? {
        guard let bundle = Bundle(url: url),
              bundle.bundleIdentifier == agentBundleID,
              let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path),
              bundleVersion(of: bundle) != nil
        else { return nil }

        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess,
              let staticCode
        else { return nil }

        var requirement: SecRequirement?
        let requirementString = "identifier \"\(agentBundleID)\""
        guard SecRequirementCreateWithString(requirementString as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCheckValidity(staticCode, [], requirement) == errSecSuccess
        else { return nil }

        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(
            staticCode,
            SecCSFlags(rawValue: kSecCSSigningInformation),
            &signingInfo
        ) == errSecSuccess,
              let info = signingInfo as? [String: Any],
              let identifier = info[kSecCodeInfoIdentifier as String] as? String,
              identifier == agentBundleID
        else { return nil }

        return bundle
    }

    private static func bundleVersion(of bundle: Bundle) -> String? {
        guard let raw = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String else {
            return nil
        }
        let version = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard SemVer(version) != nil else { return nil }
        return version
    }
}
