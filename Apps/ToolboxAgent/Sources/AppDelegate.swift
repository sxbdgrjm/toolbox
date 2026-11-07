import AppKit
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var panelController: PanelController!
    private let hotKey = HotKeyManager()
    /// 禁止 App Nap：常驻 Agent 需要及时响应设置页通知与闹钟计时。
    private var backgroundActivity: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        backgroundActivity = ProcessInfo.processInfo.beginActivity(
            options: [
                .userInitiatedAllowingIdleSystemSleep,
                .suddenTerminationDisabled,
                .automaticTerminationDisabled,
            ],
            reason: "Toolbox 常驻悬浮窗 / 闹钟调度"
        )
        panelController = PanelController()
        setupStatusItem()
        registerHotKey()
        observeMainAppEvents()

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

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("local.toolbox.debugPanelShot"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.panelController.debugSnapshotPanel(to: "/tmp/toolbox-panel.png")
            }
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("local.toolbox.debugAlarm"),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                var alarm = Alarm(title: "试响调试", content: "debug notification", mode: .countdown, countdownSeconds: 1)
                alarm.popupDuration = 30
                AlarmCenter.shared.testFire(alarm)
            }
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.modulesChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.panelController.reloadModules()
        }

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
    }

    func applicationWillTerminate(_ notification: Notification) {
        hotKey.unregister()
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
            forName: Notification.Name(SharedKeys.aiKeyNotification),
            object: nil,
            queue: .main
        ) { note in
            guard let key = note.userInfo?["key"] as? String, !key.isEmpty else { return }
            AIConfig.saveAPIKey(key)
            DistributedNotificationCenter.default().post(
                name: Notification.Name(SharedKeys.aiKeySavedNotification),
                object: nil
            )
        }
    }

    // MARK: - 状态栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: "工具箱")
            button.image?.isTemplate = true
            button.toolTip = "工具箱 · ⌘⇧Space"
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
        let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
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
        Permissions.openAccessibilitySettings()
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
            statusItem.button?.toolTip = "热键 ⌘⇧Space 注册失败（\(status)），请从菜单栏打开"
            NSLog("ToolboxAgent: hotkey register failed, OSStatus=\(status)")
        }
    }
}
