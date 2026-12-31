import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct ToolboxMainApp: App {
    @NSApplicationDelegateAdaptor(MainAppDelegate.self) private var appDelegate

    init() {
        L10n.applyAtLaunch()
    }

    var body: some Scene {
        Window(LocalizedStringKey(L10n.t("工具箱设置")), id: "settings") {
            SettingsView()
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

@MainActor
final class MainAppDelegate: NSObject, NSApplicationDelegate {
    static var openSettingsWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--self-test") {
            let ok = MainPreview.run()
            print(ok ? "SETTINGS-PREVIEW: OK" : "SETTINGS-PREVIEW: FAILED")
            exit(ok ? 0 : 1)
        }

        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.showSettingsNotification),
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                MainAppDelegate.openSettingsWindow?()
            }
        }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        AppLog.info("App", "主程序启动 v\(version)")

        // 单一 Toolbox.app：打开设置即确保内嵌 Agent 已在运行
        PanelLauncher.ensureAgentRunning()
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppLog.info("App", "主程序退出")
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainAppDelegate.openSettingsWindow?()
        }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

private struct ModuleToggle: Identifiable {
    let id: String
    let name: String
    let summary: String
    let symbol: String
    var enabled: Bool
}

final class VisibilityTracker: ObservableObject {
    @Published var visible: Bool
    /// Agent 进程是否在运行；和“面板可见”分开，避免退出后还显示“运行中”。
    @Published var agentRunning: Bool
    private var observer: NSObjectProtocol?
    private var workspaceObservers: [NSObjectProtocol] = []

    init() {
        let defaults = UserDefaults(suiteName: SharedKeys.suiteName)
        visible = defaults?.bool(forKey: SharedKeys.panelVisible) ?? false
        agentRunning = PanelLauncher.isAgentRunning

        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.panelVisibilityChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let d = UserDefaults(suiteName: SharedKeys.suiteName)
            self?.visible = d?.bool(forKey: SharedKeys.panelVisible) ?? false
        }

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            workspace.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == PanelLauncher.agentBundleID else { return }
                self?.agentRunning = true
            }
        )
        workspaceObservers.append(
            workspace.addObserver(
                forName: NSWorkspace.didTerminateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] note in
                guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      app.bundleIdentifier == PanelLauncher.agentBundleID else { return }
                self?.agentRunning = false
                self?.visible = false
            }
        )
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach { workspace.removeObserver($0) }
    }
}

final class AIKeyStatusTracker: ObservableObject {
    @Published var hasKey: Bool
    private var observer: NSObjectProtocol?

    init() {
        let defaults = UserDefaults(suiteName: SharedKeys.suiteName)
        hasKey = defaults?.bool(forKey: SharedKeys.aiHasKey) ?? false
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.aiKeySavedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let d = UserDefaults(suiteName: SharedKeys.suiteName)
            self?.hasKey = d?.bool(forKey: SharedKeys.aiHasKey) ?? false
        }
    }

    deinit {
        if let observer {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}

/// 监听悬浮窗侧保存的 AI 配置变更（P2-07），让主设置页刷新而不是用旧草稿反向覆盖。
final class AIConfigRevisionTracker: ObservableObject {
    @Published private(set) var revision = 0
    private var observer: NSObjectProtocol?

    init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(SharedKeys.aiConfigChangedNotification),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.async { self?.revision += 1 }
        }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}

/// C07-08：读取 Agent 回读的 SMAppService 真实状态，设置页不再只显示“期望开关”。
final class LaunchAtLoginStatusTracker: ObservableObject {
    @Published private(set) var note = ""
    private var observer: NSObjectProtocol?

    init() {
        let defaults = UserDefaults(suiteName: SharedKeys.suiteName)
        note = Self.note(from: defaults)
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("local.toolbox.launchAtLoginStatusChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            let d = UserDefaults(suiteName: SharedKeys.suiteName)
            DispatchQueue.main.async { self?.note = Self.note(from: d) }
        }
    }

    private static func note(from defaults: UserDefaults?) -> String {
        guard let defaults else { return "" }
        let actual = defaults.string(forKey: "launchAtLogin.actual") ?? ""
        let error = defaults.string(forKey: "launchAtLogin.error") ?? ""
        if !error.isEmpty { return "系统登录项操作失败：\(error)" }
        switch actual {
        case "enabled": return "系统登录项：已生效"
        case "requiresApproval": return "系统登录项：等待在 系统设置 → 通用 → 登录项 中批准"
        case "notFound": return "系统登录项：当前 App 尚未注册（请从 /Applications 运行）"
        default: return ""
        }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }
}

// MARK: - 数据导出 / 导入桥（设置页 ↔ 常驻 Agent）

@objc(ToolboxDataTransferXPCProtocol)
protocol ToolboxDataTransferXPCProtocol: NSObjectProtocol {
    func exportData(toPath path: String, requestID: String, reply: @escaping (Bool, String, String) -> Void)
    func importData(fromPath path: String, requestID: String, reply: @escaping (Bool, String, String) -> Void)
}

/// 与 Agent 侧 `ExportService.swift` 的 NSXPC 契约；两侧通知名/方法签名必须保持一致。
/// 发现只传匿名 listener endpoint；操作参数与回执全部走带 code-signing requirement 的 XPC 连接。
enum DataTransferBridge {
    static let discoverNotification = Notification.Name("local.toolbox.dataTransfer.discover")
    static let listenerReadyNotification = Notification.Name("local.toolbox.dataTransfer.listenerReady")
    static let endpointKey = "endpoint"
    static let endpointVersionKey = "version"
    static let endpointVersion = 1
    static let maxEndpointBytes = 64 * 1024
    static let agentRequirement = "identifier \"local.toolbox.agent\""

    /// 开机自动启动：写共享 defaults，Agent 监听该键变化后注册 / 注销登录项。
    static let launchAtLoginKey = "launchAtLogin"
    static let launchAtLoginChanged = "local.toolbox.launchAtLoginChanged"

    /// 通过带来源校验的 XPC 请求 Agent 执行导出 / 导入；completion 一定在主线程回调。
    static func request(
        isImport: Bool,
        path: String,
        requestID: String,
        completion: @escaping (_ ok: Bool, _ message: String, _ echoedRequestID: String) -> Void
    ) {
        // 只用于发现：先确保 Agent 在跑，再发 discover 等它广播 endpoint。
        PanelLauncher.ensureAgentRunning(timeout: 8) { ready in
            DispatchQueue.main.async {
                guard ready else {
                    completion(false, "悬浮窗未运行，操作未完成；请先启动悬浮窗后重试", requestID)
                    return
                }
                connectAndRequest(isImport: isImport, path: path, requestID: requestID, completion: completion)
            }
        }
    }

    private static func connectAndRequest(
        isImport: Bool,
        path: String,
        requestID: String,
        completion: @escaping (Bool, String, String) -> Void
    ) {
        var observer: NSObjectProtocol?
        var finished = false
        var connection: NSXPCConnection?
        let finish: (Bool, String) -> Void = { ok, message in
            guard !finished else { return }
            finished = true
            if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
            connection?.invalidate()
            DispatchQueue.main.async { completion(ok, message, requestID) }
        }

        observer = DistributedNotificationCenter.default().addObserver(
            forName: listenerReadyNotification,
            object: nil,
            queue: .main
        ) { note in
            guard !finished, let userInfo = note.userInfo,
                  (userInfo[endpointVersionKey] as? Int) == endpointVersion,
                  let data = userInfo[endpointKey] as? Data,
                  data.count <= maxEndpointBytes
            else { return }
            guard let endpoint = try? NSKeyedUnarchiver.unarchivedObject(
                ofClass: NSXPCListenerEndpoint.self,
                from: data
            ) else {
                finish(false, "悬浮窗返回的监听端点无效")
                return
            }
            if let currentObserver = observer {
                DistributedNotificationCenter.default().removeObserver(currentObserver)
                observer = nil
            }

            let conn = NSXPCConnection(listenerEndpoint: endpoint)
            conn.remoteObjectInterface = NSXPCInterface(with: ToolboxDataTransferXPCProtocol.self)
            conn.setCodeSigningRequirement(agentRequirement)
            conn.invalidationHandler = { finish(false, "与悬浮窗的连接中断") }
            conn.interruptionHandler = { finish(false, "与悬浮窗的连接中断") }
            connection = conn
            let proxy = conn.remoteObjectProxyWithErrorHandler { error in
                finish(false, "连接悬浮窗失败：\(error.localizedDescription)")
            }
            guard let service = proxy as? ToolboxDataTransferXPCProtocol else {
                finish(false, "悬浮窗 XPC 接口不匹配")
                return
            }
            conn.resume()
            let reply: (Bool, String, String) -> Void = { ok, message, echoed in
                if echoed != requestID {
                    finish(false, "悬浮窗回执编号不匹配，已忽略")
                } else {
                    finish(ok, message)
                }
            }
            if isImport {
                service.importData(fromPath: path, requestID: requestID, reply: reply)
            } else {
                service.exportData(toPath: path, requestID: requestID, reply: reply)
            }
        }

        DistributedNotificationCenter.default().postNotificationName(
            discoverNotification,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            finish(false, "悬浮窗没有响应，请确认悬浮窗正在运行后重试")
        }
    }

    static func postLaunchAtLoginChange() {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(launchAtLoginChanged),
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}

/// 导出 / 导入的进行中状态与结果提示：等待 XPC 回执，超时给出明确失败文案。
final class DataTransferStatus: ObservableObject {
    @Published private(set) var message = ""
    @Published private(set) var isBusy = false
    @Published private(set) var isError = false

    private var activeRequestID: String?
    private var timeoutWorkItem: DispatchWorkItem?

    deinit {
        timeoutWorkItem?.cancel()
    }

    func begin(requestID: String, label: String) {
        guard !isBusy else { return }
        activeRequestID = requestID
        isBusy = true
        isError = false
        message = "正在\(label)…"
        timeoutWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isBusy else { return }
            self.complete(message: "悬浮窗没有响应，请确认悬浮窗正在运行后重试", ok: false)
        }
        timeoutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: item)
    }

    func fail(_ text: String) {
        activeRequestID = nil
        complete(message: text, ok: false)
    }

    /// XPC 回执只在 requestID 仍是当前请求时生效；过期回执忽略。
    func completeFromBridge(requestID: String, ok: Bool, message: String) {
        guard requestID == activeRequestID else { return }
        complete(message: message.isEmpty ? (ok ? "操作完成" : "操作失败") : message, ok: ok)
    }

    private func complete(message: String, ok: Bool) {
        activeRequestID = nil
        isBusy = false
        isError = !ok
        self.message = message
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
    }
}

final class PanelStateTracker: ObservableObject {
    @Published var revision = 0
    private var observers: [NSObjectProtocol] = []

    init() {
        let center = DistributedNotificationCenter.default()
        let names = [
            SharedKeys.themeChangedNotification,
            SharedKeys.modulesChangedNotification,
            SharedKeys.panelVisibilityChangedNotification,
        ]
        for name in names {
            observers.append(
                center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                    self?.revision += 1
                }
            )
        }
    }

    deinit {
        for observer in observers {
            DistributedNotificationCenter.default().removeObserver(observer)
        }
    }
}

struct SettingsView: View {
    /// 预览渲染用：临时放大窗口高度以一次截出全部设置分区；正式运行保持 nil。
    var previewHeight: CGFloat? = nil

    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme
    private var defaults: UserDefaults? {
        MainPreview.isRendering
            ? MainPreview.previewDefaults
            : UserDefaults(suiteName: SharedKeys.suiteName)
    }

    @StateObject private var visibility = VisibilityTracker()
    @StateObject private var keyStatus = AIKeyStatusTracker()
    @StateObject private var pluginStore = MainPreview.isRendering ? MainPreview.pluginStore : PluginStore.shared
    @StateObject private var update = MainPreview.isRendering ? MainPreview.makeUpdateController() : UpdateController()
    @State private var pluginStatus = ""
    @State private var isImportingPlugin = false
    @State private var accessibilityRepairStatus = ""
    @State private var restartPromptShown = false
    @StateObject private var panelState = PanelStateTracker()
    @StateObject private var transfer = DataTransferStatus()
    @StateObject private var aiConfigTracker = AIConfigRevisionTracker()
    @StateObject private var loginStatusTracker = LaunchAtLoginStatusTracker()

    @State private var languageMode: AppLanguage = .system
    @State private var themeKind: ThemeKind = .frosted
    @State private var customConfig = CustomThemeConfig.default
    @State private var accentHex: String = "0071E3"
    @State private var panelWidth: Double = Double(PanelMetrics.defaultHeight)
    @State private var panelHeight: Double = Double(PanelMetrics.defaultHeight)
    @State private var panelOpacity: Double = 1
    @State private var panelRadius: Double = 24
    @State private var launchAtLogin = false
    @State private var modules: [ModuleToggle] = ModuleKind.allCases.map {
        ModuleToggle(
            id: $0.moduleID,
            name: $0.title,
            summary: $0.homeSubtitle,
            symbol: $0.symbol,
            enabled: true
        )
    }
    @State private var statusText: String = ""
    @State private var aiBaseURL = "https://api.deepseek.com"
    @State private var aiModel = "deepseek-flash"
    @State private var aiReasoning = "high"
    @State private var aiWebSearch = false
    @State private var aiStatus = ""
    @State private var hoveredModuleID: String?
    @State private var showLogSheet = false
    @State private var logStatus = ""

    private let accentPresets: [(name: String, hex: String)] = [
        ("蓝", "0071E3"), ("粉", "F0568C"), ("紫", "8B5CF6"),
        ("青", "0EA5E9"), ("橙", "F59E0B"), ("绿", "10B981"),
        ("红", "EF4444"), ("深灰", "3A3A3A"),
    ]

    private var palette: SettingsPalette { SettingsPalette(colorScheme) }
    private var accent: Color { Color(hexString: accentHex) }

    var body: some View {
        ZStack {
            canvas

            VStack(spacing: 0) {
                header
                scrollBody
                footer
            }
        }
        .frame(width: 560, height: previewHeight ?? 680)
        .onAppear {
            if !MainPreview.isRendering {
                MainAppDelegate.openSettingsWindow = { [openWindow] in openWindow(id: "settings") }
            }
            loadState()
            update.refresh()
        }
        .onReceive(panelState.$revision) { _ in
            reloadAppearanceState()
        }
        .onReceive(aiConfigTracker.$revision) { _ in
            reloadAIConfigFromDefaults()
        }
        .onChange(of: pluginStore.nativePluginChanged) { _, changed in
            guard changed, !restartPromptShown, !update.isUpdating else { return }
            restartPromptShown = true
            presentRestartPrompt()
        }
        .sheet(isPresented: $showLogSheet) {
            LogViewerSheet()
                .environment(\.locale, L10n.locale)
        }
        .environment(\.locale, L10n.locale)
    }

    private func presentRestartPrompt() {
        let alert = NSAlert()
        alert.messageText = "需要重启工具箱"
        alert.informativeText = "原生插件已安装、更新或删除。重启后才能加载最新代码并清理旧插件状态。"
        alert.addButton(withTitle: "现在重启")
        alert.addButton(withTitle: "稍后")
        alert.alertStyle = .informational
        let response = alert.runModal()
        pluginStore.clearNativePluginChange()
        restartPromptShown = false
        if response == .alertFirstButtonReturn {
            AppRestart.restartHost()
        }
    }

    // MARK: 画布

    private var canvas: some View {
        ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [accent.opacity(colorScheme == .dark ? 0.16 : 0.10), Color.clear],
                center: UnitPoint(x: 0.10, y: 0.0),
                startRadius: 8,
                endRadius: 420
            )
            RadialGradient(
                colors: [Color(hex: 0x8B5CF6).opacity(colorScheme == .dark ? 0.10 : 0.055), Color.clear],
                center: UnitPoint(x: 0.95, y: 0.55),
                startRadius: 8,
                endRadius: 360
            )
        }
        .ignoresSafeArea()
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 13) {
            logo

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text("工具箱")
                        .font(.system(size: 20, weight: .bold))
                    Text("v\(update.currentVersion)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(palette.fieldFill))
                        .overlay(Capsule().strokeBorder(palette.fieldStroke, lineWidth: 0.75))
                }
                Text("模块 · 主题 · 悬浮窗")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            panelStatusBadge
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.5)
        }
    }

    private var logo: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent, accent.opacity(0.70)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.42), Color.white.opacity(0.02)],
                        startPoint: .topLeading,
                        endPoint: .center
                    )
                )
            Image(systemName: "square.grid.2x2.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.16), radius: 1.5, x: 0, y: 1)
        }
        .frame(width: 48, height: 48)
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75)
        )
        .shadow(color: accent.opacity(0.30), radius: 10, x: 0, y: 4)
    }

    private var panelStatusBadge: some View {
        let running = visibility.agentRunning
        let visible = running && visibility.visible
        let tint: Color = running
            ? (visible ? Color(hex: 0x30D158) : Color.secondary.opacity(0.60))
            : Color(hex: 0xF59E0B)

        return HStack(spacing: 6) {
            Circle()
                .fill(tint)
                .frame(width: 7, height: 7)
                .shadow(color: visible ? tint.opacity(0.80) : Color.clear, radius: 3)
            Text(running ? (visible ? "悬浮窗运行中" : "悬浮窗已隐藏") : "悬浮窗未运行")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(palette.fieldFill))
        .overlay(Capsule().strokeBorder(palette.fieldStroke, lineWidth: 0.75))
        .animation(.easeInOut(duration: 0.2), value: visible)
    }

    // MARK: 滚动内容

    private var scrollBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                themeSection
                if themeKind == .custom {
                    customSection
                }
                appearanceSection
                moduleSection
                pluginSection
                versionSection
                logSection
                panelSection
                aiSection
                permissionSection
                languageSection
                dataSection
            }
            .padding(.horizontal, 22)
            .padding(.top, 18)
            .padding(.bottom, 22)
        }
        .scrollIndicators(.automatic)
    }

    // MARK: 主题

    private var themeSection: some View {
        SettingsSectionCard(
            symbol: "paintpalette.fill",
            title: "主题",
            subtitle: "选择悬浮窗的视觉风格",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(ThemeKind.allCases, id: \.self) { kind in
                        SettingsThemePreviewCard(
                            kind: kind,
                            custom: customConfig,
                            accentHex: accentHex,
                            selected: themeKind == kind
                        ) {
                            themeKind = kind
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .onChange(of: themeKind) { _, newValue in
                    newValue.save(to: defaults)
                    pushThemeChange()
                    statusText = "已切换主题：\(newValue.displayName)"
                }

                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 0.5)

                accentRow
            }
        }
    }

    private var accentRow: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("强调色")
                    .font(.system(size: 12, weight: .medium))
                Text("高亮 · 胶囊 · 选中态")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 96, alignment: .leading)

            HStack(spacing: 2) {
                ForEach(accentPresets, id: \.hex) { preset in
                    SettingsAccentSwatch(
                        hex: preset.hex,
                        name: preset.name,
                        selected: accentHex == preset.hex
                    ) {
                        accentHex = preset.hex
                        defaults?.set(preset.hex, forKey: SharedKeys.accentHex)
                        pushThemeChange()
                    }
                }
            }

            Spacer(minLength: 0)

            Text("#\(accentHex.uppercased())")
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    // MARK: 外观

    private var appearanceSection: some View {
        SettingsSectionCard(
            symbol: "rectangle.resize",
            title: "面板外观",
            subtitle: "拖动面板右边缘调宽度、下边缘调高度",
            tint: accent
        ) {
            VStack(spacing: 12) {
                // 展开态是正方形：一个滑杆同时控制宽高
                sliderRow("尺寸", value: $panelHeight, range: Double(PanelMetrics.minHeight)...Double(PanelMetrics.maxHeight), step: 10) {
                    String(format: "%.0f", $0)
                }
                .onChange(of: panelHeight) { _, value in
                    defaults?.set(Double(value), forKey: SharedKeys.panelHeight)
                    defaults?.set(true, forKey: SharedKeys.panelHeightCustomized)
                    defaults?.set(Double(value), forKey: SharedKeys.panelWidth)
                    panelWidth = value
                    pushThemeChange()
                }

                if themeKind == .custom {
                    Text("圆角与不透明度在「自定义主题」里调整")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    sliderRow("透明度", value: $panelOpacity, range: 0.6...1.0, step: 0.01) {
                        String(format: "%.0f%%", $0 * 100)
                    }
                    .onChange(of: panelOpacity) { _, value in
                        defaults?.set(Double(value), forKey: SharedKeys.panelOpacity)
                        pushThemeChange()
                    }

                    sliderRow("圆角", value: $panelRadius, range: 8...28, step: 1) {
                        String(format: "%.0f", $0)
                    }
                    .onChange(of: panelRadius) { _, value in
                        defaults?.set(Double(value), forKey: SharedKeys.panelRadius)
                        pushThemeChange()
                    }
                }
            }
        }
    }

    // MARK: 自定义主题

    private var customSection: some View {
        SettingsSectionCard(
            symbol: "slider.horizontal.3",
            title: "自定义主题",
            subtitle: "预设、渐变背景、圆角、不透明度与字体",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    ForEach(CustomThemeConfig.presets) { preset in
                        SettingsPresetChip(
                            name: preset.name,
                            topHex: preset.config.topHex,
                            bottomHex: preset.config.bottomHex,
                            usesGradient: preset.config.usesGradient,
                            selected: customConfig == preset.config,
                            accent: accent
                        ) {
                            customConfig = preset.config
                            persistCustom()
                        }
                    }
                    Spacer(minLength: 0)
                }

                HStack(spacing: 12) {
                    Toggle("渐变背景", isOn: gradientBinding)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .font(.system(size: 11, weight: .medium))

                    Spacer(minLength: 0)

                    HStack(spacing: 5) {
                        Text("上")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        ColorPicker("", selection: colorBinding(\.topHex))
                            .labelsHidden()
                    }
                    HStack(spacing: 5) {
                        Text("下")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        ColorPicker("", selection: colorBinding(\.bottomHex))
                            .labelsHidden()
                            .disabled(!customConfig.usesGradient)
                            .opacity(customConfig.usesGradient ? 1 : 0.35)
                    }
                }

                sliderRow("圆角", value: customRadiusBinding, range: 8...32, step: 1) {
                    String(format: "%.0f", $0)
                }

                sliderRow("不透明度", value: customOpacityBinding, range: 0.6...1.0, step: 0.01) {
                    String(format: "%.0f%%", $0 * 100)
                }

                HStack(spacing: 12) {
                    Text("字体")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .leading)
                    Picker("", selection: customFontBinding) {
                        ForEach(CustomFontChoice.allCases, id: \.self) { choice in
                            Text(choice.displayName).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }
        }
    }

    private var gradientBinding: Binding<Bool> {
        Binding(
            get: { customConfig.usesGradient },
            set: { customConfig.usesGradient = $0; persistCustom() }
        )
    }

    private var customRadiusBinding: Binding<Double> {
        Binding(
            get: { customConfig.radius },
            set: { customConfig.radius = $0; persistCustom() }
        )
    }

    private var customOpacityBinding: Binding<Double> {
        Binding(
            get: { customConfig.opacity },
            set: { customConfig.opacity = $0; persistCustom() }
        )
    }

    private var customFontBinding: Binding<CustomFontChoice> {
        Binding(
            get: { customConfig.font },
            set: { customConfig.font = $0; persistCustom() }
        )
    }

    private func colorBinding(_ keyPath: WritableKeyPath<CustomThemeConfig, String>) -> Binding<Color> {
        Binding(
            get: { Color(hexString: customConfig[keyPath: keyPath]) },
            set: { newColor in
                customConfig[keyPath: keyPath] = hexString(from: newColor)
                persistCustom()
            }
        )
    }

    private func persistCustom() {
        customConfig.save(to: defaults)
        pushThemeChange()
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        display: @escaping (Double) -> String
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)

            Slider(value: value, in: range, step: step)
                .tint(accent)

            SettingsValueChip(text: display(value.wrappedValue), tint: accent)
                .frame(width: 58, alignment: .trailing)
        }
    }

    private func hexString(from color: Color) -> String {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.black
        let red = Int(round(nsColor.redComponent * 255))
        let green = Int(round(nsColor.greenComponent * 255))
        let blue = Int(round(nsColor.blueComponent * 255))
        return String(format: "%02X%02X%02X", red, green, blue)
    }

    // MARK: 模块

    private var moduleSection: some View {
        SettingsSectionCard(
            symbol: "square.grid.2x2.fill",
            title: "模块",
            subtitle: "控制悬浮窗首页显示的内容",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 2) {
                    ForEach($modules) { $module in
                        moduleRow(module: $module)

                        if module.id != modules.last?.id {
                            Rectangle()
                                .fill(palette.divider)
                                .frame(height: 0.5)
                                .padding(.leading, 51)
                        }
                    }
                }

                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 9.5))
                    Text("开关控制模块是否显示在悬浮窗首页，修改后立即生效。")
                }
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
                .padding(.top, 2)
            }
        }
    }

    private func moduleRow(module: Binding<ModuleToggle>) -> some View {
        let item = module.wrappedValue
        let isHovered = hoveredModuleID == item.id

        return HStack(spacing: 11) {
            SettingsIconTile(
                symbol: item.symbol,
                gradient: moduleGradient(for: item.id),
                size: 30,
                symbolSize: 13,
                symbolColor: .white,
                borderColor: .white.opacity(0.24),
                glowOpacity: 0.28
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.system(size: 12.5, weight: .medium))
                Text(item.summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: module.enabled)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: item.enabled) { _, newValue in
                    defaults?.set(newValue, forKey: SharedKeys.moduleEnabledKey(item.id))
                    DistributedNotificationCenter.default().post(
                        name: Notification.Name(SharedKeys.modulesChangedNotification),
                        object: nil
                    )
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isHovered ? accent.opacity(colorScheme == .dark ? 0.14 : 0.08) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { inside in
            hoveredModuleID = inside ? item.id : (hoveredModuleID == item.id ? nil : hoveredModuleID)
        }
        .animation(.easeOut(duration: 0.14), value: isHovered)
    }

    private func moduleGradient(for id: String) -> [Color] {
        switch id {
        case "com.toolbox.paste":
            return [Color(hex: 0xFF9F0A), Color(hex: 0xFF6B35)]
        case "com.toolbox.launcher":
            return [Color(hex: 0x0A84FF), Color(hex: 0x5AC8FA)]
        case "com.toolbox.calc":
            return [Color(hex: 0x30D158), Color(hex: 0x0EA5E9)]
        case "com.toolbox.ai":
            return [Color(hex: 0x8B5CF6), Color(hex: 0xF0568C)]
        default:
            return [accent, accent.opacity(0.75)]
        }
    }

    // MARK: 悬浮窗

    private var panelSection: some View {
        SettingsSectionCard(
            symbol: "macwindow",
            title: "悬浮窗",
            subtitle: "显示状态与全局快捷键",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(visibility.visible ? Color(hex: 0x30D158) : Color.secondary.opacity(0.45))
                            .frame(width: 7, height: 7)
                            .shadow(
                                color: visibility.visible ? Color(hex: 0x30D158).opacity(0.85) : Color.clear,
                                radius: 3
                            )
                        Text(visibility.visible ? "悬浮窗正在显示" : "悬浮窗已隐藏")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .animation(.easeInOut(duration: 0.2), value: visibility.visible)

                    Spacer(minLength: 8)

                    SettingsActionPill(
                        title: visibility.visible ? "关闭悬浮窗" : "显示悬浮窗",
                        symbol: visibility.visible ? "eye.slash.fill" : "eye.fill",
                        tint: accent
                    ) {
                        PanelLauncher.togglePanel()
                    }
                }

                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 0.5)

                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        SettingsKeycap(label: "⌘")
                        SettingsKeycap(label: "⇧")
                        SettingsKeycap(label: "Space")
                    }
                    Text("唤出 / 收起悬浮窗")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "accessibility")
                        .font(.system(size: 10))
                        .padding(.top, 1)
                    Text("自动粘贴需要 macOS 辅助功能权限；首次使用会在悬浮窗内提示，按提示授权即可。")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: AI

    // MARK: 版本管理

    private var versionSection: some View {
        SettingsSectionCard(
            symbol: "arrow.triangle.2.circlepath",
            title: "版本管理",
            subtitle: "GitHub 更新 · 升级包 · 回滚",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    SettingsIconTile(
                        symbol: "shippingbox.fill",
                        gradient: [Color(hex: 0x0EA5E9), Color(hex: 0x6366F1)],
                        size: 30,
                        symbolSize: 13,
                        symbolColor: .white,
                        borderColor: .white.opacity(0.24),
                        glowOpacity: 0.28
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L10n.format("工具箱 v%@", update.currentVersion))
                            .font(.system(size: 12, weight: .medium))
                    }
                    Spacer(minLength: 8)
                    SettingsGhostButton(title: "导入升级包…", symbol: "square.and.arrow.down") {
                        importPackageOrUpdate()
                    }
                    .disabled(isImportingPlugin || update.isUpdating || update.isCheckingGitHub)
                }

                HStack(spacing: 8) {
                    if update.isCheckingGitHub {
                        ProgressView().controlSize(.mini)
                        Text("正在检查 GitHub 更新…")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    } else {
                        SettingsGhostButton(title: "检查 GitHub 更新", symbol: "arrow.down.circle") {
                            update.checkGitHubUpdate()
                        }
                        .disabled(isImportingPlugin || update.isUpdating)
                    }
                    Spacer(minLength: 0)
                }
                Toggle(isOn: Binding(
                    get: { update.includeBeta },
                    set: { update.setIncludeBeta($0) }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("接收 Beta 测试版更新")
                            .font(.system(size: 12, weight: .medium))
                        Text("开启后会检查 vX.Y.Z-beta.XX 预发布版本；Beta 版本默认开启。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isImportingPlugin || update.isUpdating || update.isCheckingGitHub)

                Text("读取 GitHub Release 的 .toolboxupdate.zip；下载后仍会校验包并询问是否安装。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let rollbackVersion = update.rollbackVersion {
                    Rectangle()
                        .fill(palette.divider)
                        .frame(height: 0.5)
                    HStack(alignment: .center, spacing: 10) {
                        Text(L10n.format("可回滚到 v%@", rollbackVersion))
                            .font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 8)
                        SettingsGhostButton(title: "回滚上一版", symbol: "arrow.uturn.backward") {
                            update.rollback()
                        }
                        .disabled(isImportingPlugin || update.isUpdating || update.isCheckingGitHub)
                    }
                }

                if let last = update.state.history.last {
                    let action = last.action == "rollback" ? "回滚" : "安装"
                    Text(L10n.format("最近记录：%@ v%@", L10n.translate(action), last.version))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                if !update.status.isEmpty {
                    Text(update.status)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    // MARK: 诊断日志

    private var logSection: some View {
        SettingsSectionCard(
            symbol: "doc.text.magnifyingglass",
            title: "诊断日志",
            subtitle: "排错 · 更新记录 · 反馈",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    SettingsIconTile(
                        symbol: "doc.text.fill",
                        gradient: [Color(hex: 0x6366F1), Color(hex: 0x8B5CF6)],
                        size: 30,
                        symbolSize: 13,
                        symbolColor: .white,
                        borderColor: .white.opacity(0.24),
                        glowOpacity: 0.28
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("记录启动、更新与报错等诊断信息，保存在本机。")
                            .font(.system(size: 12, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("不记录 AI Key、剪贴板或对话内容；超过 512 KB 自动轮转。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                }
                HStack(spacing: 8) {
                    SettingsGhostButton(title: "查看日志", symbol: "doc.text.magnifyingglass") {
                        showLogSheet = true
                    }
                    SettingsGhostButton(title: "复制日志", symbol: "doc.on.doc") {
                        copyLogFromSettings()
                    }
                    Spacer(minLength: 0)
                    SettingsGhostButton(title: "日志目录", symbol: "folder") {
                        openLogDirectory()
                    }
                }
                if !logStatus.isEmpty {
                    Text(logStatus)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func copyLogFromSettings() {
        let snapshot = AppLog.recentText(maxBytes: 256 * 1024)
        guard !snapshot.isEmpty else {
            logStatus = L10n.t("暂无日志可复制")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(snapshot, forType: .string)
        logStatus = L10n.t("已复制最近日志")
    }

    private func openLogDirectory() {
        AppLog.ensureDirectory()
        NSWorkspace.shared.open(AppLog.directoryURL)
    }

    private var pluginSection: some View {
        SettingsSectionCard(
            symbol: "puzzlepiece.extension.fill",
            title: "插件",
            subtitle: "导入插件包 · 增加新功能",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        let moduleCount = pluginStore.plugins.reduce(0) { $0 + ($1.manifest.modules?.count ?? 0) + ($1.manifest.native?.modules.count ?? 0) }
                        Text(L10n.format("已安装 %lld 个插件 · %lld 个模块", pluginStore.plugins.count, moduleCount))
                            .font(.system(size: 12, weight: .medium))
                        Text("插件可以给工具箱增加新的模块和按钮。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    SettingsGhostButton(title: "导入插件 / 升级包…", symbol: "square.and.arrow.down") {
                        importPackageOrUpdate()
                    }
                    .disabled(isImportingPlugin || update.isUpdating || update.isCheckingGitHub)
                    SettingsGhostButton(title: "打开目录", symbol: "folder") {
                        try? FileManager.default.createDirectory(
                            at: PluginStore.defaultDirectory,
                            withIntermediateDirectories: true
                        )
                        NSWorkspace.shared.open(PluginStore.defaultDirectory)
                    }
                }

                if pluginStore.plugins.isEmpty {
                    Text("还没有插件。点「导入插件 / 升级包…」选择插件包或升级包即可。")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(pluginStore.plugins.enumerated()), id: \.element.id) { index, plugin in
                            HStack(spacing: 10) {
                                SettingsIconTile(
                                    symbol: plugin.manifest.displayIcon,
                                    gradient: [Color(hexValue: plugin.manifest.displayTintHex), Color(hexValue: plugin.manifest.displayTintHex).opacity(0.7)],
                                    size: 28,
                                    symbolSize: 12,
                                    symbolColor: .white,
                                    borderColor: .white.opacity(0.2),
                                    glowOpacity: 0.2
                                )

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(plugin.manifest.name)
                                        .font(.system(size: 12, weight: .medium))
                                    Text("v\(plugin.manifest.version) · \(plugin.manifest.permissionSummary)")
                                        .font(.system(size: 9.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer(minLength: 6)

                                Toggle("", isOn: Binding(
                                    get: { pluginStore.isEnabled(plugin.id) },
                                    set: { pluginStore.setEnabled(plugin.id, $0) }
                                ))
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.mini)

                                Button(pluginStore.isTrusted(plugin.id) ? "已信任" : "信任") {
                                    toggleTrust(plugin)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(
                                    pluginStore.isTrusted(plugin.id)
                                        ? Color(hex: 0xFF9F0A)
                                        : Color.secondary
                                )
                                .help("完全信任：放开文件路径、本机网络与 Shell 确认")

                                Button("导出") {
                                    exportPlugin(plugin)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)

                                Button("删除") {
                                    deletePlugin(plugin)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundStyle(Color(hex: 0xD7263D))
                            }
                            .padding(.vertical, 7)
                            .padding(.horizontal, 10)

                            if index != pluginStore.plugins.count - 1 {
                                Divider().opacity(0.5).padding(.leading, 48)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
                }

                if !pluginStore.loadFailures.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(pluginStore.loadFailures, id: \.self) { name in
                            HStack(spacing: 6) {
                                Text(L10n.format("插件加载失败：%@", name))
                                    .font(.system(size: 10))
                                    .foregroundStyle(Color(hex: 0xFF9F0A))
                                    .lineLimit(1)
                                Button("删除") {
                                    let alert = NSAlert()
                                    alert.messageText = "删除加载失败的插件？"
                                    alert.informativeText = "将删除目录「\(name)」及其中可能存在的 values.json、output 等数据，无法恢复。"
                                    alert.addButton(withTitle: "删除")
                                    alert.addButton(withTitle: "取消")
                                    guard alert.runModal() == .alertFirstButtonReturn else { return }
                                    do {
                                        try pluginStore.uninstallFailed(directoryName: name)
                                        pluginStatus = "已删除加载失败的插件：\(name)"
                                    } catch {
                                        pluginStatus = "删除失败：\(error.localizedDescription)"
                                    }
                                }
                                .font(.system(size: 10))
                            }
                        }
                    }
                }

                if !pluginStatus.isEmpty {
                    Text(pluginStatus)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func importPackageOrUpdate() {
        guard !isImportingPlugin, !update.isUpdating, !update.isCheckingGitHub else { return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if UpdatePackage.looksLikeUpdate(url) {
            update.importPackage(from: url)
        } else {
            importZipPlugin(url)
        }
    }

    private func importZipPlugin(_ url: URL) {
        guard !isImportingPlugin, !update.isUpdating, !update.isCheckingGitHub else { return }
        isImportingPlugin = true
        pluginStatus = "正在校验插件包…"
        Task { @MainActor in
            defer { self.isImportingPlugin = false }
            do {
                // C26-15：插件 zip 的解压与安全检查放后台，不阻塞设置窗口。
                let prepared = try await Task.detached(priority: .userInitiated) {
                    try PluginPackage.prepare(from: url)
                }.value
                defer { PluginPackage.cleanup(prepared) }
                var extra = [
                    "类型：zip 插件包",
                    "包内文件：\(prepared.fileCount) 个（\(ByteCountFormatter.string(fromByteCount: Int64(prepared.totalBytes), countStyle: .file))）",
                ]
                if let postInstall = prepared.manifest.postInstall {
                    extra.append("安装脚本：\(postInstall)（仅在完全信任时执行）")
                }
                if let native = prepared.manifest.native {
                    extra.append("原生模块：\(native.modules.map(\.title).joined(separator: "、"))（dylib 会作为本机代码加载；插件崩溃会导致面板退出）")
                }
                guard let trusted = self.confirmPluginImport(prepared.manifest, extra: extra) else {
                    self.pluginStatus = ""
                    return
                }
                if prepared.manifest.native != nil, !trusted {
                    self.pluginStatus = "原生插件需要完全信任，未安装"
                    return
                }
                let installed = try self.pluginStore.installPreparedPackage(prepared)
                self.finishImport(installed, trusted: trusted)
                if trusted, let postInstall = installed.postInstall {
                    self.runPostInstallScript(postInstall, pluginID: installed.id)
                } else if !trusted, installed.postInstall != nil {
                    self.pluginStatus += "；安装脚本未执行（需要完全信任）"
                }
            } catch {
                self.pluginStatus = "导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func finishImport(_ manifest: PluginManifest, trusted: Bool) {
        if trusted {
            pluginStore.setTrusted(manifest.id, true)
        }
        let trustNote = trusted ? "（完全信任已开启）" : ""
        pluginStatus = pluginStore.isEnabled(manifest.id)
            ? "已导入：\(manifest.name)\(trustNote)（保留原开关）"
            : "已导入并停用：\(manifest.name)\(trustNote)，在列表里开启后生效"
    }

    private func confirmPluginImport(_ manifest: PluginManifest, extra: [String]) -> Bool? {
        let allActions = manifest.allActions
        let hostInfo = pluginHosts(in: allActions)
        let shortcuts = allActions.compactMap { $0.kind == .runShortcut ? $0.shortcut : nil }
        let previous = pluginStore.plugin(id: manifest.id)?.manifest
        let addedPermissions = Set(manifest.permissions)
            .subtracting(previous?.permissions ?? [])
            .sorted { $0.rawValue < $1.rawValue }
        let highRisk: Set<PluginPermission> = [.shell, .files, .network, .shortcuts, .native]
        let riskyPermissions = manifest.permissions.filter { highRisk.contains($0) }
        var details = [
            "权限：\(manifest.permissionSummary)",
        ]
        if !allActions.isEmpty {
            details.append("功能：\(allActions.map(\.title).joined(separator: "、"))")
        }
        if let native = manifest.native {
            details.append("原生模块：\(native.modules.map(\.title).joined(separator: "、"))")
        }
        if !extra.isEmpty { details.insert(contentsOf: extra, at: 0) }
        if !riskyPermissions.isEmpty {
            details.append("⚠ 高危权限：\(riskyPermissions.map(\.displayName).joined(separator: "、"))")
        }
        if !addedPermissions.isEmpty {
            details.append("本次新增权限：\(addedPermissions.map(\.displayName).joined(separator: "、"))")
        }
        if !hostInfo.hosts.isEmpty {
            details.append("将访问：\(hostInfo.hosts.joined(separator: "、"))")
        }
        if hostInfo.hasVariables {
            details.append("部分 http URL 含变量：实际域名由运行时字段决定，请确认字段来源。")
        }
        if !shortcuts.isEmpty {
            details.append("将运行快捷指令：\(shortcuts.joined(separator: "、"))")
        }
        details.append(
            pluginStore.predictedEnabledAfterInstall(manifest)
                ? "导入后保留原启用状态（本次没有新增权限）。"
                : "导入后默认停用，需在列表里手动启用。"
        )

        let trustCheckbox = NSButton(
            checkboxWithTitle: "完全信任：放开文件路径 / 本机网络 / Shell 确认，并允许脚本修改宿主（高风险）",
            target: nil,
            action: nil
        )
        trustCheckbox.frame = NSRect(x: 0, y: 0, width: 480, height: 20)
        trustCheckbox.sizeToFit()

        let alert = NSAlert()
        alert.messageText = "导入插件「\(manifest.name)」？"
        alert.informativeText = details.joined(separator: "\n")
        alert.accessoryView = trustCheckbox
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        return trustCheckbox.state == .on
    }

    private func runPostInstallScript(_ script: String, pluginID: String) {
        guard let installed = pluginStore.plugin(id: pluginID) else { return }
        let directory = installed.directory
        let scriptURL = directory.appendingPathComponent(script)
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            pluginStatus = "已导入，但安装脚本不存在：\(script)"
            return
        }
        let output = directory.appendingPathComponent("output", isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let interpreter = postInstallInterpreter(for: script)
        let command = [
            "TOOLBOX_PLUGIN_DIR=\(PluginPackage.shellQuote(directory.path))",
            "TOOLBOX_PLUGIN_OUTPUT=\(PluginPackage.shellQuote(output.path))",
            "TOOLBOX_APP_BUNDLE=\(PluginPackage.shellQuote(HostPaths.appBundlePath))",
            "/usr/bin/env \(interpreter) \(PluginPackage.shellQuote(scriptURL.path))",
        ].joined(separator: " ")
        pluginStatus = "正在运行安装脚本：\(script)"
        let generation = pluginStore.installationGeneration(for: pluginID)
        Task {
            let result = await PluginShellRunner.execute(command, workingDirectory: output, timeout: 120)
            let shouldResign = installed.manifest.resignHost == true
            await MainActor.run {
                // C07-06：脚本运行期间插件可能被卸载/重装；旧脚本的结果不得影响新插件或再次重签宿主。
                guard pluginStore.installationGeneration(for: pluginID) == generation,
                      let current = pluginStore.plugin(id: pluginID),
                      current.id == pluginID else {
                    pluginStatus = "安装脚本执行期间插件已变更，已忽略旧脚本结果"
                    return
                }
                var message: String
                if result.timedOut {
                    message = "已导入，但安装脚本超过 120 秒被终止"
                } else if result.status == 0 {
                    message = "已导入，安装脚本执行完成"
                } else {
                    message = "已导入，但安装脚本失败（退出码 \(result.status)）"
                }

                // 脚本可能已经修改了宿主；只要跑过且声明 resignHost，就必须重签并校验。
                if shouldResign {
                    if resignHostApp() {
                        message += "；宿主已重新签名并通过校验"
                    } else {
                        message += "；宿主签名失败，请手动执行 codesign"
                    }
                }
                pluginStatus = message
            }
        }
    }

    private func pluginHosts(in actions: [PluginAction]) -> (hosts: [String], hasVariables: Bool) {
        var hosts: [String] = []
        var hasVariables = false
        for action in actions where action.kind == .http {
            guard let raw = action.url else { continue }
            if raw.contains("{{") {
                hasVariables = true
                continue
            }
            if let host = URL(string: raw)?.host, !hosts.contains(host) {
                hosts.append(host)
            }
        }
        return (hosts, hasVariables)
    }

    private func exportPlugin(_ plugin: PluginStore.InstalledPlugin) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(plugin.manifest.id).toolboxplugin.zip"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try pluginStore.exportPackageData(for: plugin.id)
            try data.write(to: url, options: .atomic)
            pluginStatus = "已导出：\(url.lastPathComponent)"
        } catch {
            pluginStatus = "导出失败：\(error.localizedDescription)"
        }
    }

    private func resignHostApp() -> Bool {
        do {
            try UpdateManager.signAppBundle(URL(fileURLWithPath: HostPaths.appBundlePath))
            return true
        } catch {
            pluginStatus = "宿主重签失败：\(error.localizedDescription)"
            return false
        }
    }

    private func runCodesign(_ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0
        } catch {
            return false
        }
    }

    private func postInstallInterpreter(for script: String) -> String {
        switch (script as NSString).pathExtension.lowercased() {
        case "py": return "python3"
        case "js": return "node"
        case "swift": return "swift"
        case "rb": return "ruby"
        default: return "sh"
        }
    }

    private func toggleTrust(_ plugin: PluginStore.InstalledPlugin) {
        if pluginStore.isTrusted(plugin.id) {
            pluginStore.setTrusted(plugin.id, false)
            pluginStatus = "已取消完全信任：\(plugin.manifest.name)"
            return
        }
        let alert = NSAlert()
        alert.messageText = "完全信任「\(plugin.manifest.name)」？"
        alert.informativeText = """
        开启后将放开该插件的以下限制：
        · 文件：可按任意路径读取/写入（不再弹文件选择器或限定 output 目录）
        · 网络：可访问本机/内网地址并跟随重定向
        · Shell：执行命令不再逐次确认
        只对你自己编写或完全信任的插件开启，高风险操作可能损坏数据或泄露隐私。
        """
        alert.addButton(withTitle: "开启完全信任")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        pluginStore.setTrusted(plugin.id, true)
        pluginStatus = "已开启完全信任：\(plugin.manifest.name)"
    }

    private func deletePlugin(_ plugin: PluginStore.InstalledPlugin) {
        let alert = NSAlert()
        alert.messageText = "删除插件「\(plugin.manifest.name)」？"
        alert.informativeText = "将删除插件目录、字段值、output 文件以及 Keychain 中保存的 secret，无法恢复。"
        alert.addButton(withTitle: "删除")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        do {
            try pluginStore.uninstall(id: plugin.id)
            pluginStatus = "已删除：\(plugin.manifest.name)"
        } catch {
            pluginStatus = "删除失败：\(error.localizedDescription)"
        }
    }

    private var aiSection: some View {
        SettingsSectionCard(
            symbol: "sparkles",
            title: "AI 助手",
            subtitle: "接口与密钥 · 仅保存在本机",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                labeledTextField("API 地址", text: $aiBaseURL, placeholder: "https://api.deepseek.com")
                labeledTextField("模型", text: $aiModel, placeholder: "deepseek-flash")

                HStack(spacing: 12) {
                    fieldLabel("推理等级")
                    SettingsReasoningPicker(selection: $aiReasoning, tint: accent)
                        .frame(maxWidth: .infinity)
                }

                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 0.5)

                Toggle(isOn: $aiWebSearch) {
                    HStack(spacing: 11) {
                        SettingsIconTile(
                            symbol: "globe",
                            gradient: [Color(hex: 0x0EA5E9), Color(hex: 0x8B5CF6)],
                            size: 30,
                            symbolSize: 13,
                            symbolColor: .white,
                            borderColor: .white.opacity(0.24),
                            glowOpacity: 0.28
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text("联网搜索（DeepSeek Search）")
                                .font(.system(size: 12, weight: .medium))
                            Text("开启后每条消息先检索网页；Search 约 ¥5/1000 次，建议搭配「低」推理等级。")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(!AIConfig.isDeepSeekHost(aiBaseURL))

                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 0.5)

                HStack(spacing: 12) {
                    fieldLabel("API Key")

                    HStack(spacing: 6) {
                        Circle()
                            .fill(keyStatus.hasKey ? Color(hex: 0x2ECC71) : Color(hex: 0xFF9F0A))
                            .frame(width: 7, height: 7)
                        Text(keyStatus.hasKey ? "已配置（Keychain）" : "未配置")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    SettingsActionPill(
                        title: "在悬浮窗中配置",
                        symbol: "arrow.up.forward.app",
                        tint: accent
                    ) {
                        DistributedNotificationCenter.default().post(
                            name: Notification.Name(SharedKeys.showAISettingsNotification),
                            object: nil
                        )
                    }
                }

                HStack(spacing: 10) {
                    SettingsActionPill(
                        title: "保存 AI 设置",
                        symbol: "checkmark.circle.fill",
                        tint: accent
                    ) {
                        saveAISettings()
                    }

                    if !aiStatus.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(accent)
                            Text(aiStatus)
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                        }
                        .transition(.opacity)
                    }

                    Spacer(minLength: 0)
                }
                .animation(.easeInOut(duration: 0.2), value: aiStatus)

                HStack(spacing: 5) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 9.5))
                    Text("Key 只存 Keychain（由悬浮窗保管），不写入配置文件或日志。")
                }
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            }
        }
    }

    private func fieldLabel(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(.secondary)
            .frame(width: 62, alignment: .leading)
    }

    private func fieldChrome<Field: View>(@ViewBuilder _ field: () -> Field) -> some View {
        field()
            .font(.system(size: 12.5))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(palette.fieldFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(palette.fieldStroke, lineWidth: 0.75)
            )
    }

    private func labeledTextField(_ label: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 12) {
            fieldLabel(label)
            fieldChrome {
                TextField(placeholder, text: text)
                    .textFieldStyle(.plain)
            }
        }
    }

    private func saveAISettings() {
        // C26-08：先校验全部字段，再统一写入，避免模型为空时 baseURL 已被半保存。
        let trimmedModel = aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            aiStatus = "请填写模型名"
            return
        }
        guard let normalizedBaseURL = AIConfig.normalizedBaseURL(aiBaseURL) else {
            aiStatus = "地址无效：需要 http(s)；非本机服务必须使用 https"
            return
        }
        guard AIConfig.setBaseURL(normalizedBaseURL) else {
            aiStatus = "地址无效：需要 http(s)；非本机服务必须使用 https"
            return
        }
        aiBaseURL = AIConfig.baseURL
        aiModel = trimmedModel
        AIConfig.model = trimmedModel
        AIConfig.reasoning = aiReasoning
        AIConfig.providerID = AIConfig.detectedProviderID
        if AIConfig.isDeepSeek {
            AIConfig.webSearch = aiWebSearch
        } else {
            AIConfig.webSearch = false
            aiWebSearch = false
        }
        aiStatus = "已保存"
        // 统一递增配置版本并广播，悬浮窗与主设置页互相同步（P2-07）。
        AIConfig.commitConfigChange()
    }

    /// 悬浮窗侧保存了 AI 配置后刷新字段；若本页有未保存修改会被最新值覆盖，避免旧草稿反向覆盖新配置。
    private func reloadAIConfigFromDefaults() {
        let d = defaults ?? UserDefaults(suiteName: SharedKeys.suiteName)
        aiBaseURL = d?.string(forKey: "ai.baseURL") ?? "https://api.deepseek.com"
        aiModel = d?.string(forKey: "ai.model") ?? "deepseek-flash"
        aiReasoning = d?.string(forKey: "ai.reasoning") ?? "high"
        aiWebSearch = d?.object(forKey: "ai.webSearch") as? Bool ?? false
        aiStatus = "已同步最新 AI 配置"
    }

    // MARK: 辅助功能授权

    private var permissionSection: some View {
        SettingsSectionCard(
            symbol: "accessibility",
            title: "辅助功能",
            subtitle: "自动粘贴 · 控制电脑",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("系统显示已开启但仍提示未授权？")
                            .font(.system(size: 12, weight: .medium))
                        Text("更新后旧授权可能已失效，需要重置并重新添加 ToolboxAgent。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    SettingsGhostButton(title: "打开系统设置", symbol: "gearshape") {
                        if !Permissions.openAccessibilitySettings() {
                            accessibilityRepairStatus = "无法自动打开系统设置；请手动前往 系统设置 → 隐私与安全性 → 辅助功能。"
                        }
                    }
                    SettingsGhostButton(title: "修复授权…", symbol: "wrench.and.screwdriver") {
                        repairAccessibility()
                    }
                }
                if !accessibilityRepairStatus.isEmpty {
                    Text(accessibilityRepairStatus)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func repairAccessibility() {
        let alert = NSAlert()
        alert.messageText = "修复辅助功能授权？"
        alert.informativeText = """
        将清除 Toolbox 和 ToolboxAgent 的旧辅助功能授权并打开系统设置。
        1. 如列表仍有旧条目，用 − 删除
        2. 用 + 添加：/Applications/Toolbox.app/Contents/Library/Helper/ToolboxAgent.app
        3. 打开 ToolboxAgent 开关并允许
        """
        alert.addButton(withTitle: "重置并打开设置")
        alert.addButton(withTitle: "取消")
        alert.alertStyle = .warning
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        switch Permissions.resetAccessibilityAuthorization() {
        case .success:
            accessibilityRepairStatus = "旧授权已清除，请在系统设置中重新添加 ToolboxAgent。"
            Permissions.openAccessibilitySettings()
        case .failure(let error):
            accessibilityRepairStatus = "重置失败：\(error.localizedDescription)"
        }
    }

    // MARK: 语言

    private var languageSection: some View {
        SettingsSectionCard(
            symbol: "globe",
            title: "语言",
            subtitle: "界面语言 · 重启后生效",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("界面语言", selection: $languageMode) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .onChange(of: languageMode) { _, newValue in
                    guard newValue != L10n.selectedLanguage else { return }
                    L10n.setSelected(newValue)
                    presentLanguageRestartPrompt(newValue)
                }

                Text("切换语言后需要重启工具箱；代码注释与更新记录不随语言切换。")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func presentLanguageRestartPrompt(_ language: AppLanguage) {
        let alert = NSAlert()
        alert.messageText = L10n.t("需要重启工具箱")
        alert.informativeText = L10n.format("界面语言已切换为「%@」，重启后生效。", language.displayName)
        alert.addButton(withTitle: L10n.t("现在重启"))
        alert.addButton(withTitle: L10n.t("稍后"))
        alert.alertStyle = .informational
        if alert.runModal() == .alertFirstButtonReturn {
            AppRestart.restartHost()
        }
    }

    // MARK: 数据与启动

    private var dataSection: some View {
        SettingsSectionCard(
            symbol: "externaldrive.fill",
            title: "数据与启动",
            subtitle: "备份迁移 · 开机自动运行",
            tint: accent
        ) {
            VStack(alignment: .leading, spacing: 12) {
                Toggle(isOn: $launchAtLogin) {
                    HStack(spacing: 11) {
                        SettingsIconTile(
                            symbol: "power",
                            gradient: [Color(hex: 0x30D158), Color(hex: 0x0EA5E9)],
                            size: 30,
                            symbolSize: 13,
                            symbolColor: .white,
                            borderColor: .white.opacity(0.24),
                            glowOpacity: 0.28
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text("开机自动启动")
                                .font(.system(size: 12, weight: .medium))
                            Text("登录 macOS 后在后台启动悬浮窗（Agent），闹钟和模板才随时可用。")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: launchAtLogin) { _, newValue in
                    // loadState 回填同值时也会触发 onChange，这里只在真的变化时写入。
                    let stored = defaults?.bool(forKey: DataTransferBridge.launchAtLoginKey) ?? false
                    guard stored != newValue else { return }
                    defaults?.set(newValue, forKey: DataTransferBridge.launchAtLoginKey)
                    DataTransferBridge.postLaunchAtLoginChange()
                    statusText = newValue ? "已开启开机自动启动" : "已关闭开机自动启动"
                }

                if !loginStatusTracker.note.isEmpty {
                    Text(loginStatusTracker.note)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Rectangle()
                    .fill(palette.divider)
                    .frame(height: 0.5)

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("数据备份")
                            .font(.system(size: 12, weight: .medium))
                        Text("导出模板 / 快捷方式 / 闹钟 / AI 对话到 JSON；不含 API Key。")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    SettingsGhostButton(title: "导出数据…", symbol: "square.and.arrow.up") {
                        exportData()
                    }
                    .disabled(transfer.isBusy)
                    SettingsGhostButton(title: "导入数据…", symbol: "square.and.arrow.down") {
                        importData()
                    }
                    .disabled(transfer.isBusy)
                }

                if transfer.isBusy || !transfer.message.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if transfer.isBusy {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                                .frame(width: 12, height: 12)
                        } else {
                            Image(systemName: transfer.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(transfer.isError ? Color(hex: 0xFF9F0A) : Color(hex: 0x2ECC71))
                        }
                        Text(transfer.message)
                            .font(.system(size: 10.5))
                            .foregroundStyle(transfer.isError ? Color(hex: 0xFF9F0A) : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: transfer.isBusy)
            .animation(.easeInOut(duration: 0.2), value: transfer.message)
        }
    }

    // MARK: 导出 / 导入

    private func exportData() {
        guard !transfer.isBusy else { return }
        let panel = NSSavePanel()
        panel.title = "导出工具箱数据"
        panel.prompt = "导出"
        panel.nameFieldStringValue = backupFileName()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        guard !transfer.isBusy else { return }
        let requestID = UUID().uuidString
        transfer.begin(requestID: requestID, label: "导出")
        DataTransferBridge.request(isImport: false, path: url.path, requestID: requestID) { ok, message, echoed in
            transfer.completeFromBridge(requestID: echoed, ok: ok, message: message)
        }
    }

    private func importData() {
        guard !transfer.isBusy else { return }
        let panel = NSOpenPanel()
        panel.title = "导入工具箱数据"
        panel.prompt = "导入"
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let alert = NSAlert()
        alert.messageText = "导入会覆盖当前数据"
        alert.informativeText = "模板、快捷方式、闹钟和 AI 对话都会被备份文件替换，API Key 不受影响。是否继续？"
        alert.alertStyle = .warning
        alert.addButton(withTitle: "导入")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard !transfer.isBusy else { return }
        let requestID = UUID().uuidString
        transfer.begin(requestID: requestID, label: "导入")
        DataTransferBridge.request(isImport: true, path: url.path, requestID: requestID) { ok, message, echoed in
            transfer.completeFromBridge(requestID: echoed, ok: ok, message: message)
        }
    }

    private func backupFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmm"
        return "ToolboxBackup-\(formatter.string(from: Date())).json"
    }

    // MARK: 底部

    private var footer: some View {
        HStack(spacing: 8) {
            if !statusText.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(accent)
                    Text(statusText)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .transition(.opacity)
            }

            Spacer(minLength: 12)

            HStack(spacing: 5) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9))
                Text("本地保存；AI 对话会发送到你配置的服务商")
                    .font(.system(size: 10))
            }
            .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 11)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(palette.divider)
                .frame(height: 0.5)
        }
        .animation(.easeInOut(duration: 0.2), value: statusText)
    }

    // MARK: 状态

    private func loadState() {
        languageMode = L10n.selectedLanguage
        themeKind = ThemeKind.load(from: defaults)
        customConfig = CustomThemeConfig.load(from: defaults)
        if let hex = defaults?.string(forKey: SharedKeys.accentHex) {
            accentHex = hex
        }
        panelWidth = panelHeight
        let heightCustomized = defaults?.bool(forKey: SharedKeys.panelHeightCustomized) ?? false
        let savedHeight = defaults?.number(forKey: SharedKeys.panelHeight).map { CGFloat($0) }
        panelHeight = Double(
            PanelMetrics.resolvedHeight(saved: savedHeight, customized: heightCustomized)
        )
        if let opacity = defaults?.number(forKey: SharedKeys.panelOpacity) {
            panelOpacity = min(max(opacity, 0.6), 1.0)
        }
        if let radius = defaults?.number(forKey: SharedKeys.panelRadius) {
            panelRadius = min(max(radius, 8), 28)
        }
        aiBaseURL = defaults?.string(forKey: "ai.baseURL") ?? "https://api.deepseek.com"
        aiModel = defaults?.string(forKey: "ai.model") ?? "deepseek-flash"
        aiReasoning = defaults?.string(forKey: "ai.reasoning") ?? "high"
        aiWebSearch = defaults?.object(forKey: "ai.webSearch") as? Bool ?? false
        launchAtLogin = defaults?.bool(forKey: DataTransferBridge.launchAtLoginKey) ?? false

        modules = modules.map { row in
            var copy = row
            if let saved = defaults?.object(forKey: SharedKeys.moduleEnabledKey(row.id)) as? Bool {
                copy.enabled = saved
            }
            return copy
        }
    }

    /// 面板侧改了主题/尺寸/模块时，只刷新外观状态，不覆盖正在编辑的 AI 字段。
    private func reloadAppearanceState() {
        themeKind = ThemeKind.load(from: defaults)
        customConfig = CustomThemeConfig.load(from: defaults)
        if let hex = defaults?.string(forKey: SharedKeys.accentHex) {
            accentHex = hex
        }
        panelWidth = panelHeight
        let heightCustomized = defaults?.bool(forKey: SharedKeys.panelHeightCustomized) ?? false
        let savedHeight = defaults?.number(forKey: SharedKeys.panelHeight).map { CGFloat($0) }
        panelHeight = Double(
            PanelMetrics.resolvedHeight(saved: savedHeight, customized: heightCustomized)
        )
        if let opacity = defaults?.number(forKey: SharedKeys.panelOpacity) {
            panelOpacity = min(max(opacity, 0.6), 1.0)
        }
        if let radius = defaults?.number(forKey: SharedKeys.panelRadius) {
            panelRadius = min(max(radius, 8), 28)
        }
        modules = modules.map { row in
            var copy = row
            if let saved = defaults?.object(forKey: SharedKeys.moduleEnabledKey(row.id)) as? Bool {
                copy.enabled = saved
            }
            return copy
        }
    }

    private func pushThemeChange() {
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.themeChangedNotification),
            object: nil
        )
    }
}

extension Color {
    init(hexString: String) {
        let value = UInt32(hexString, radix: 16) ?? 0x0071E3
        self.init(
            .sRGB,
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255,
            opacity: 1
        )
    }
}
