import AppKit
import SwiftUI

@main
struct ToolboxMainApp: App {
    @NSApplicationDelegateAdaptor(MainAppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("工具箱设置", id: "settings") {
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
            MainAppDelegate.openSettingsWindow?()
        }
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
    @StateObject private var panelState = PanelStateTracker()

    @State private var themeKind: ThemeKind = .frosted
    @State private var customConfig = CustomThemeConfig.default
    @State private var accentHex: String = "0071E3"
    @State private var panelWidth: Double = 376
    @State private var panelHeight: Double = Double(PanelMetrics.defaultHeight)
    @State private var panelOpacity: Double = 1
    @State private var panelRadius: Double = 24
    @State private var modules: [ModuleToggle] = [
        ModuleToggle(id: "com.toolbox.paste", name: "文本模板", summary: "保存常用文本，复制或直接粘贴", symbol: "doc.text", enabled: true),
        ModuleToggle(id: "com.toolbox.launcher", name: "快速启动", summary: "网页 · 文件 · 文件夹", symbol: "square.grid.2x2", enabled: true),
        ModuleToggle(id: "com.toolbox.calc", name: "计算器", summary: "四则运算 · 百分比 · 括号", symbol: "function", enabled: true),
        ModuleToggle(id: "com.toolbox.timer", name: "计时器", summary: "秒表 · 倒计时 · 到点弹窗", symbol: "timer", enabled: true),
        ModuleToggle(id: "com.toolbox.alarm", name: "闹钟", summary: "倒计时 · 定时 · 每周循环 · 弹窗提醒", symbol: "alarm", enabled: true),
        ModuleToggle(id: "com.toolbox.ai", name: "AI 助手", summary: "Markdown · 流式输出 · 联网搜索", symbol: "sparkles", enabled: true),
    ]
    @State private var statusText: String = ""
    @State private var aiBaseURL = "https://api.deepseek.com"
    @State private var aiModel = "deepseek-flash"
    @State private var aiReasoning = "high"
    @State private var aiWebSearch = false
    @State private var aiStatus = ""
    @State private var hoveredModuleID: String?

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
        }
        .onReceive(panelState.$revision) { _ in
            reloadAppearanceState()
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
                    Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.3.0")")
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
                panelSection
                aiSection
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
                sliderRow("宽度", value: $panelWidth, range: 300...640, step: 10) {
                    String(format: "%.0f", $0)
                }
                .onChange(of: panelWidth) { _, value in
                    defaults?.set(Double(value), forKey: SharedKeys.panelWidth)
                    pushThemeChange()
                }

                sliderRow("高度", value: $panelHeight, range: Double(PanelMetrics.minHeight)...Double(PanelMetrics.maxHeight), step: 10) {
                    String(format: "%.0f", $0)
                }
                .onChange(of: panelHeight) { _, value in
                    defaults?.set(Double(value), forKey: SharedKeys.panelHeight)
                    defaults?.set(true, forKey: SharedKeys.panelHeightCustomized)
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
        guard AIConfig.setBaseURL(aiBaseURL) else {
            aiStatus = "地址无效：需要 http(s)；非本机服务必须使用 https"
            return
        }
        let trimmedModel = aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedModel.isEmpty else {
            aiStatus = "请填写模型名"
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
        themeKind = ThemeKind.load(from: defaults)
        customConfig = CustomThemeConfig.load(from: defaults)
        if let hex = defaults?.string(forKey: SharedKeys.accentHex) {
            accentHex = hex
        }
        if let width = defaults?.number(forKey: SharedKeys.panelWidth),
           width >= 300 {
            panelWidth = min(max(width, 300), 640)
        }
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
        if let width = defaults?.number(forKey: SharedKeys.panelWidth), width >= 300 {
            panelWidth = min(max(width, 300), 640)
        }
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
