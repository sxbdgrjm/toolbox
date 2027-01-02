import AppKit
import Carbon.HIToolbox
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panelController: PanelController!
    private let hotKey = HotKeyManager()
    /// 禁止 App Nap：常驻 Agent 需要及时响应设置页通知与闹钟计时。
    private var backgroundActivity: NSObjectProtocol?
    /// 开机自动启动：共享 defaults 中的期望值变化时重新注册 / 注销登录项。
    private var launchAtLoginObserver: NSObjectProtocol?

    /// 与主 App 设置页一致：共享 defaults 键 / 分布式通知名。
    private static let launchAtLoginKey = "launchAtLogin"
    private static let launchAtLoginChangedNotification = "local.toolbox.launchAtLoginChanged"
    /// C07-08：回读 SMAppService 真实状态并写回共享 defaults，设置页据此显示“已生效 / 等待批准 / 失败”。
    private static let launchAtLoginActualKey = "launchAtLogin.actual"
    private static let launchAtLoginErrorKey = "launchAtLogin.error"
    private static let launchAtLoginStatusNotification = "local.toolbox.launchAtLoginStatusChanged"

    func applicationDidFinishLaunching(_ notification: Notification) {
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [
                .userInitiatedAllowingIdleSystemSleep,
                .suddenTerminationDisabled,
                .automaticTerminationDisabled,
            ],
            reason: "Toolbox 常驻悬浮窗 / 闹钟调度"
        )
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        AppLog.info("Agent", "Agent 启动 v\(version)")
        panelController = PanelController()
        setupStatusItem()
        registerHotKey()
        observeMainAppEvents()
        setupLaunchAtLogin()

        #if DEBUG
        // 调试：--drag-test 验证悬浮球拖动
        if CommandLine.arguments.contains("--drag-test") {
            panelController.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.panelController.debugPrepareBallAndDrag(dx: 120)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) {
                NSApp.terminate(nil)
            }
        }
        #endif

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.modulesChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.reloadModules()
        }

        #if DEBUG
        // 调试：--alarm-test 3 秒后触发一次真实闹钟，验证排程 / 弹窗 / 自动收起
        if CommandLine.arguments.contains("--alarm-test") {
            var alarm = Alarm(
                title: "测试闹钟",
                content: "这是从屏幕右上角滑出的弹窗，验证排程、提示音与自动收起。",
                mode: .countdown,
                countdownSeconds: 3
            )
            alarm.background = AlarmBackground(kind: .gradient, topHex: "FF9A7B", bottomHex: "F0568C")
            alarm.popupDuration = 6
            alarm.soundMode = .once
            let alarmID = alarm.id

            MainActor.assumeIsolated { AlarmStore.shared.add(alarm) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
                MainActor.assumeIsolated { AlarmStore.shared.delete(id: alarmID) }
                NSApp.terminate(nil)
            }
        }
        #endif

        // 调试：--show 启动即显示面板
        // 调试：--open-settings 验证"打开设置"能否拉起主 App
        if CommandLine.arguments.contains("--open-settings") {
            panelController.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.panelController.openMainApp()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                NSApp.terminate(nil)
            }
        }

        if CommandLine.arguments.contains("--show") {
            panelController.show()
        }

        #if DEBUG
        // 调试：--demo-cycle 自动演示"展开 → 悬浮球 → 展开"
        if CommandLine.arguments.contains("--demo-cycle") {
            panelController.show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.panelController.toggleForm()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak self] in
                self?.panelController.toggleForm()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
                NSApp.terminate(nil)
            }
        }
        #endif
    }

    func applicationWillTerminate(_ notification: Notification) {
        defer { AppLog.shared.flush() }
        AppLog.info("Agent", "Agent 退出")
        panelController?.prepareForTermination()
        hotKey.unregister()
        if let launchAtLoginObserver {
            DistributedNotificationCenter.default().removeObserver(launchAtLoginObserver)
        }
    }

    // MARK: - 开机自动启动（登录项）

    /// 启动时按共享 defaults 同步一次；设置页开关变化时通过分布式通知立即应用。
    /// 失败只记录日志：ad-hoc 签名 / 用户拒绝时仍可手动启动，不影响其他功能。
    private func setupLaunchAtLogin() {
        applyLaunchAtLogin(desiredLaunchAtLogin())
        launchAtLoginObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(Self.launchAtLoginChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.applyLaunchAtLogin(self.desiredLaunchAtLogin())
        }
    }

    private func desiredLaunchAtLogin() -> Bool {
        UserDefaults(suiteName: SharedKeys.suiteName)?.bool(forKey: Self.launchAtLoginKey) ?? false
    }

    private func applyLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        var failure: String?
        do {
            if enabled {
                // 已注册（含等待用户在系统设置里批准）时无需重复注册。
                if service.status != .enabled && service.status != .requiresApproval {
                    try service.register()
                    NSLog("ToolboxAgent: 已注册开机自动启动（登录项）")
                }
            } else {
                // .requiresApproval 表示已在系统设置里注册但等待用户批准，同样需要注销。
                if service.status == .enabled || service.status == .requiresApproval {
                    try service.unregister()
                    NSLog("ToolboxAgent: 已关闭开机自动启动（登录项）")
                }
            }
        } catch {
            failure = error.localizedDescription
            NSLog("ToolboxAgent: 登录项\(enabled ? "注册" : "注销")失败（status=\(service.status.rawValue)）")
        }
        // 回读系统真实状态（而不是把期望开关当结果）。
        publishLaunchAtLoginStatus(error: failure)
    }

    /// 把 SMAppService 的真实状态与最近一次失败原因写回共享 defaults 并通知设置页（C07-08）。
    private func publishLaunchAtLoginStatus(error: String?) {
        let defaults = UserDefaults(suiteName: SharedKeys.suiteName)
        defaults?.set(Self.statusString(SMAppService.mainApp.status), forKey: Self.launchAtLoginActualKey)
        defaults?.set(error, forKey: Self.launchAtLoginErrorKey)
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(Self.launchAtLoginStatusNotification),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private static func statusString(_ status: SMAppService.Status) -> String {
        switch status {
        case .enabled: return "enabled"
        case .requiresApproval: return "requiresApproval"
        case .notRegistered: return "notRegistered"
        case .notFound: return "notFound"
        @unknown default: return "unknown"
        }
    }

    // MARK: - 与主 App 的通信

    private func observeMainAppEvents() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.showPanelNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.show()
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.togglePanelNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.toggleVisibility()
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.themeChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.reloadAppearance()
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.showAISettingsNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.openAISettings()
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.aiKeySavedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.refreshAPIKeyStatus()
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.aiConfigChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            AIConfig.invalidateKeyPresenceCache()
            self?.panelController.refreshAPIKeyStatus()
        }
    }

    // MARK: - 状态栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: L10n.t("工具箱"))
            button.image?.isTemplate = true
            button.toolTip = L10n.t("工具箱 · ⌘⇧Space")
        }

        let menu = NSMenu()
        menu.addItem(item("显示 / 隐藏面板", #selector(toggleVisibility), ""))
        menu.addItem(item("打开设置…", #selector(openSettings), ","))
        menu.addItem(.separator())
        menu.addItem(item("展开 / 收起为悬浮球", #selector(toggleForm), ""))
        menu.addItem(item("切换主题", #selector(cycleTheme), ""))
        menu.addItem(.separator())
        menu.addItem(item("辅助功能权限…", #selector(openAccessibility), ""))
        menu.addItem(.separator())
        menu.addItem(item("退出工具箱", #selector(quit), "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let menuItem = NSMenuItem(title: L10n.t(title), action: action, keyEquivalent: key)
        menuItem.target = self
        return menuItem
    }

    @objc private func toggleVisibility() {
        panelController.toggleVisibility()
    }

    @objc private func openSettings() {
        panelController.openMainApp()
    }

    @objc private func toggleForm() {
        panelController.toggleForm()
    }

    @objc private func cycleTheme() {
        panelController.cycleTheme()
    }

    @objc private func openAccessibility() {
        // C23-02：两个候选 URL 都打不开时，明确提示用户手动前往系统设置。
        if !Permissions.openAccessibilitySettings() {
            NSApp.activate(ignoringOtherApps: true)
            Permissions.presentAccessibilitySettingsFallbackAlert()
        }
    }

    @objc private func quit() {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: "local.toolbox.main")
            .forEach { $0.terminate() }
        NSApp.terminate(nil)
    }

    // MARK: - 全局热键

    private func registerHotKey() {
        let status = hotKey.register(
            keyCode: 49,
            carbonModifiers: HotKeyManager.commandShift
        )
        hotKey.onFire = { [weak self] in
            self?.panelController.toggleVisibility()
        }
        if status != noErr {
            statusItem.button?.toolTip = L10n.format("热键 ⌘⇧Space 注册失败（%@），请从菜单栏打开", String(status))
            NSLog("ToolboxAgent: hotkey register failed, OSStatus=\(status)")
        }
    }
}
