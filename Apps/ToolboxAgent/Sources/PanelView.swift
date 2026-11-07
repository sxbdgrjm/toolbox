import AppKit
import SwiftUI

struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

/// macOS 26+ 的真实液态玻璃。
@available(macOS 26.0, *)
struct LiquidGlassBackground: NSViewRepresentable {
    var cornerRadius: CGFloat
    var tint: Color

    func makeNSView(context: Context) -> NSGlassEffectView {
        let view = NSGlassEffectView()
        view.style = .regular
        view.cornerRadius = cornerRadius
        view.tintColor = NSColor(tint)
        return view
    }

    func updateNSView(_ view: NSGlassEffectView, context: Context) {
        view.cornerRadius = cornerRadius
        view.tintColor = NSColor(tint)
    }
}

/// 预览态 / 低版本系统上的液态玻璃近似：半透明白 + 顶部高光 + 底部染色。
/// 预览时底下的彩绘壁纸会透上来，接近真实玻璃观感。
struct SimulatedGlassBackground: View {
    let theme: ThemeTokens
    let tint: Color

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.adaptive(light: Color.white.opacity(0.68), dark: Color.white.opacity(0.16)),
                    Color.adaptive(light: Color.white.opacity(0.44), dark: Color.white.opacity(0.07)),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.adaptive(light: Color.white.opacity(0.52), dark: Color.white.opacity(0.10)), Color.clear],
                center: .init(x: 0.18, y: 0.02),
                startRadius: 2,
                endRadius: 320
            )
            LinearGradient(
                colors: [Color.clear, tint.opacity(0.45)],
                startPoint: .center,
                endPoint: .bottomTrailing
            )
        }
    }
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var store: PasteStore
    @ObservedObject var launcherStore: LauncherStore
    @ObservedObject var alarmStore: AlarmStore = AlarmStore.shared
    let actions: PanelActions
    var solidBackground: Bool = false
    var isPreview: Bool = false

    var body: some View {
        let theme = model.theme
        GeometryReader { proxy in
            let isRound = proxy.size.width <= 80
            let cornerRadius = isRound ? theme.ballSize * 0.285 : theme.cornerRadius
            let shape: AnyShape = AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            ZStack {
                backdrop(theme)
                if !model.isTransitioning {
                    if model.isCollapsed {
                        BallView(theme: theme, actions: actions, isPreview: isPreview)
                    } else {
                        ExpandedView(
                            model: model,
                            store: store,
                            launcherStore: launcherStore,
                            alarmStore: alarmStore,
                            actions: actions,
                            theme: theme,
                            isPreview: isPreview
                        )
                    }
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipShape(shape)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(theme.borderColor, lineWidth: theme.borderWidth)
            }
            .overlay {
                // 顶部一道玻璃高光，让面板看起来像一块有厚度的玻璃
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [theme.panelHighlight, Color.white.opacity(0)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
        }
        .animation(.easeOut(duration: 0.10), value: model.isTransitioning)
    }

    @ViewBuilder
    private func backdrop(_ theme: ThemeTokens) -> some View {
        ZStack {
            switch theme.backdrop {
            case .solid(let color):
                color
            case .gradient(let colors):
                LinearGradient(
                    colors: colors,
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .material(let material):
                if solidBackground {
                    Color.adaptive(light: Color(white: 0.955), dark: Color(white: 0.17))
                } else if isPreview {
                    SimulatedGlassBackground(theme: theme, tint: theme.accent.opacity(0.5))
                } else {
                    VisualEffectBackground(material: material)
                }
            case .glass(let tint):
                if solidBackground {
                    Color.adaptive(light: Color(white: 0.955), dark: Color(white: 0.17))
                } else if isPreview {
                    SimulatedGlassBackground(theme: theme, tint: tint)
                } else if #available(macOS 26.0, *) {
                    LiquidGlassBackground(cornerRadius: theme.cornerRadius, tint: tint)
                } else {
                    VisualEffectBackground(material: .hudWindow)
                }
            }

            if let tint = theme.panelTint {
                Rectangle().fill(tint)
            }

            if theme.isGlass {
                // 玻璃的折射：左上柔光 + 右下染色 + 底边反光
                RadialGradient(
                    colors: [Color.adaptive(light: Color.white.opacity(0.30), dark: Color.white.opacity(0.08)), Color.clear],
                    center: .init(x: 0.22, y: 0.04),
                    startRadius: 2,
                    endRadius: 300
                )
                .allowsHitTesting(false)

                RadialGradient(
                    colors: [Color.adaptive(light: Color.white.opacity(0.22), dark: Color.white.opacity(0.06)), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 2,
                    endRadius: 320
                )
                .allowsHitTesting(false)

                LinearGradient(
                    colors: [Color.clear, Color.white.opacity(0.10)],
                    startPoint: .center,
                    endPoint: .bottom
                )
                .allowsHitTesting(false)
            }
        }
        .opacity(theme.opacity)
    }
}

// MARK: - 悬浮球（收起态：窗口徽标）

/// 收起后不再是圆形球，而是一枚「小窗口徽标」：统一 2×2 窗格图标，
/// 按主题呈现不同材质——扁平化纯色、液态玻璃玻璃质感、自定义渐变高光。
struct BallView: View {
    let theme: ThemeTokens
    let actions: PanelActions
    var isPreview: Bool = false

    @State private var hovering = false

    private var size: CGFloat { theme.ballSize }
    private var corner: CGFloat { size * 0.285 }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
    }

    var body: some View {
        ZStack {
            background
            highlights
            glyph
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: borderWidth))
        .contentShape(shape)
        .animation(.spring(response: 0.24, dampingFraction: 0.72), value: hovering)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("展开面板") { actions.toggleForm() }
            Button("切换主题") { actions.cycleTheme() }
            Button("打开设置…") { actions.openMainApp() }
            Divider()
            Button("退出工具箱") { actions.quit() }
        }
        .help("点击展开 · 拖动移动 · 右键更多")
    }

    // MARK: 材质

    @ViewBuilder
    private var background: some View {
        switch theme.kind {
        case .flat:
            theme.accent
        case .custom:
            Rectangle().fill(theme.accentFill)
        case .liquid:
            if isPreview {
                SimulatedGlassBackground(theme: theme, tint: Color.white.opacity(0.20))
            } else if #available(macOS 26.0, *) {
                LiquidGlassBackground(cornerRadius: corner, tint: Color.white.opacity(0.12))
            } else {
                VisualEffectBackground(material: .hudWindow)
            }
        }
    }

    @ViewBuilder
    private var highlights: some View {
        switch theme.kind {
        case .flat:
            // 扁平：只留一点点顶部线性高光
            shape.fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.16), Color.clear],
                    startPoint: .top,
                    endPoint: .center
                )
            )
        case .liquid:
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.34),
                        Color.white.opacity(0.04),
                        Color.black.opacity(0.06),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            shape.fill(
                RadialGradient(
                    colors: [Color.white.opacity(0.30), Color.clear],
                    center: .init(x: 0.22, y: 0.06),
                    startRadius: 1,
                    endRadius: size * 0.9
                )
            )
        case .custom:
            shape.fill(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.34),
                        Color.white.opacity(0.02),
                        Color.black.opacity(0.10),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }
    }

    private var glyph: some View {
        Image(systemName: theme.ballSymbol)
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(theme.kind == .liquid ? theme.accent : Color.white)
            .shadow(
                color: theme.kind == .liquid ? Color.white.opacity(0.45) : Color.black.opacity(0.28),
                radius: 1.2,
                x: 0,
                y: 1
            )
            .scaleEffect(hovering ? 1.12 : 1)
    }

    private var borderColor: Color {
        switch theme.kind {
        case .flat:
            return Color.primary.opacity(0.10)
        case .liquid:
            return Color.white.opacity(0.55)
        case .custom:
            return Color.white.opacity(0.35)
        }
    }

    private var borderWidth: CGFloat {
        theme.kind == .liquid ? 0.8 : 0.6
    }
}

// MARK: - 展开面板

struct ExpandedView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var store: PasteStore
    @ObservedObject var launcherStore: LauncherStore
    @ObservedObject var alarmStore: AlarmStore = AlarmStore.shared
    let actions: PanelActions
    let theme: ThemeTokens
    var isPreview: Bool = false

    var body: some View {
        VStack(spacing: 0) {
            header
            HairlineDivider(theme: theme)
            content
            HairlineDivider(theme: theme)
            footer
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 10) {
            if model.isSearching {
                IconActionButton(
                    symbol: "chevron.left",
                    theme: theme,
                    size: 28,
                    help: "返回（esc）"
                ) {
                    closeSearch()
                }

                IconTile(symbol: "magnifyingglass", tint: theme.accent, theme: theme, size: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text("搜索")
                        .font(.system(size: 14, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                    Text("模板 · 启动项 · 模块 · 操作")
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
            } else if let module = model.activeModule {
                IconActionButton(
                    symbol: "chevron.left",
                    theme: theme,
                    size: 28,
                    help: "返回模块列表"
                ) {
                    withAnimation(.easeOut(duration: 0.16)) { model.activeModule = nil }
                }

                IconTile(symbol: module.symbol, tint: module.tint, theme: theme, size: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text(module.title)
                        .font(.system(size: 14, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                    Text(module.homeSubtitle)
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }
            } else {
                IconTile(
                    symbol: "square.grid.2x2.fill",
                    tint: theme.accent,
                    theme: theme,
                    size: 34,
                    forceStyle: .solid
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text("工具箱")
                        .font(.system(size: 15.5, weight: .bold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                    Text(homeSubtitle)
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                }
            }

            Spacer(minLength: 6)

            if !model.isSearching, model.activeModule == nil {
                IconActionButton(symbol: "magnifyingglass", theme: theme, help: "搜索（⌘F）") {
                    openSearch()
                }
                IconActionButton(
                    symbol: "slider.horizontal.3",
                    theme: theme,
                    active: model.isManagingModules,
                    help: model.isManagingModules ? "完成管理" : "管理模块"
                ) {
                    withAnimation(.easeOut(duration: 0.15)) {
                        model.isManagingModules.toggle()
                    }
                }
                IconActionButton(symbol: "paintpalette.fill", theme: theme, help: "切换主题") {
                    actions.cycleTheme()
                }
            }
            IconActionButton(symbol: "chevron.up", theme: theme, help: "收起为悬浮球") {
                actions.toggleForm()
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 56)
        .contentShape(Rectangle())
        .onHover { inside in
            if inside {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }

    private var homeSubtitle: String {
        if model.isManagingModules {
            return "点卡片开关模块 · 再点一次完成"
        }
        let count = ModuleKind.allCases.filter { model.isModuleEnabled($0) }.count
        return "\(count) 个模块已就绪 · 点击卡片进入"
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        ZStack {
            if model.isSearching {
                SearchView(
                    model: model,
                    store: store,
                    launcherStore: launcherStore,
                    theme: theme,
                    actions: actions
                ) {
                    closeSearch()
                }
                .transition(.opacity)
            } else if let module = model.activeModule {
                detail(module)
                    .onDisappear { actions.resignKey() }
                    .transition(
                        .asymmetric(
                            insertion: .opacity.combined(with: .offset(y: 8)),
                            removal: .opacity
                        )
                    )
            } else {
                homeGrid
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeOut(duration: 0.16), value: model.activeModule)
        .animation(.easeOut(duration: 0.14), value: model.isSearching)
    }

    private func openSearch() {
        model.searchQuery = ""
        withAnimation(.easeOut(duration: 0.14)) {
            model.isSearching = true
        }
        actions.becomeKey()
    }

    private func closeSearch() {
        withAnimation(.easeOut(duration: 0.14)) {
            model.isSearching = false
            model.searchQuery = ""
        }
        actions.resignKey()
    }

    @ViewBuilder
    private var homeGrid: some View {
        let visibleModules = model.isManagingModules
            ? ModuleKind.allCases
            : ModuleKind.allCases.filter { model.isModuleEnabled($0) }

        if visibleModules.isEmpty {
            emptyState
        } else {
            GeometryReader { proxy in
                let rows = rowChunks(visibleModules)
                let spacing: CGFloat = 10
                let available = proxy.size.height - 24
                let rowCount = CGFloat(max(rows.count, 1))
                let cardHeight = min(168, max(96, (available - spacing * (rowCount - 1)) / rowCount))

                VStack(spacing: spacing) {
                    ForEach(rows, id: \.first?.id) { row in
                        HStack(spacing: spacing) {
                            ForEach(row) { module in
                                ModuleCardView(
                                    module: module,
                                    theme: theme,
                                    isManaging: model.isManagingModules,
                                    isEnabled: model.isModuleEnabled(module),
                                    badge: badge(for: module),
                                    isWide: row.count == 1
                                ) {
                                    if model.isManagingModules {
                                        actions.setModuleEnabled(module, !model.isModuleEnabled(module))
                                    } else {
                                        withAnimation(.easeOut(duration: 0.16)) {
                                            model.activeModule = module
                                        }
                                    }
                                }
                            }
                        }
                        .frame(height: cardHeight)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 12)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            IconTile(symbol: "square.grid.2x2", tint: theme.accent, theme: theme, size: 44)
                .padding(.bottom, 2)
            Text("所有模块都关闭了")
                .font(.system(size: 12.5, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            Button("去管理里开启") {
                withAnimation(.easeOut(duration: 0.15)) { model.isManagingModules = true }
            }
            .buttonStyle(.plain)
            .font(.system(size: 10.5, design: theme.fontDesign))
            .foregroundStyle(theme.accent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func rowChunks(_ modules: [ModuleKind]) -> [[ModuleKind]] {
        stride(from: 0, to: modules.count, by: 2).map {
            Array(modules[$0 ..< min($0 + 2, modules.count)])
        }
    }

    /// 卡片底部的小标签：给每个模块一点「活数据」，卡片不至于空荡。
    private func badge(for module: ModuleKind) -> String {
        switch module {
        case .paste:
            return "\(store.templates.count) 条模板"
        case .launcher:
            return "\(launcherStore.entries.count) 个启动项"
        case .calculator:
            return "本地运算"
        case .alarm:
            let enabled = alarmStore.alarms.filter { $0.isEnabled }.count
            return enabled == 0 ? "暂无闹钟" : "\(enabled) 个已开启"
        case .ai:
            return AIConfig.hasAPIKey ? "Key 已配置" : "待配置 Key"
        }
    }

    @ViewBuilder
    private func detail(_ module: ModuleKind) -> some View {
        switch module {
        case .paste:
            PasteModuleView(
                store: store,
                theme: theme,
                onPaste: actions.paste,
                onNotify: { model.statusText = $0 }
            )
        case .launcher:
            LauncherView(
                store: launcherStore,
                theme: theme,
                onCollapse: actions.toggleForm,
                onHideForPicker: actions.hidePanel,
                onShow: actions.showPanel
            )
        case .calculator:
            CalculatorView(theme: theme, onBecomeKey: actions.becomeKey)
        case .alarm:
            AlarmView(
                store: alarmStore,
                theme: theme,
                onNotify: { model.statusText = $0 },
                onHideForPicker: actions.hidePanel,
                onShow: actions.showPanel
            )
        case .ai:
            AIChatView(theme: theme)
        }
    }

    // MARK: 底部

    private var footer: some View {
        HStack(spacing: 7) {
            StatusDot(color: model.accessibilityGranted ? theme.accent : Color(hex: 0xF59E0B))
            Text(model.statusText ?? "拖动标题移动 · 点条目直接粘贴")
                .font(.system(size: 10.5, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            Spacer(minLength: 6)
            KeyCap(text: "⌘⇧Space", theme: theme)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - 首页模块卡片

private struct ModuleCardView: View {
    let module: ModuleKind
    let theme: ThemeTokens
    let isManaging: Bool
    let isEnabled: Bool
    let badge: String
    var isWide: Bool = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if isWide {
                    wideContent
                } else {
                    stackedContent
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .cardSurface(theme, glow: theme.cardGlow ? module.tint : nil)
        .opacity(isManaging && !isEnabled ? 0.55 : 1)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help(isManaging ? "点击开启 / 关闭该模块" : module.title)
    }

    private var stackedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                IconTile(symbol: module.symbol, tint: module.tint, theme: theme, size: 34)
                Spacer(minLength: 0)
                trailingAccessory
            }

            Spacer(minLength: 8)

            Text(module.title)
                .font(.system(size: 13.5, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)

            Text(module.homeSubtitle)
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            Spacer(minLength: 6)

            Text(badge)
                .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
        }
    }

    private var wideContent: some View {
        HStack(spacing: 10) {
            IconTile(symbol: module.symbol, tint: module.tint, theme: theme, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title)
                    .font(.system(size: 13.5, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                Text(module.homeSubtitle)
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            Text(badge)
                .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
            trailingAccessory
        }
    }

    @ViewBuilder
    private var trailingAccessory: some View {
        if isManaging {
            Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isEnabled ? theme.accent : theme.tertiaryText)
        } else {
            Image(systemName: "chevron.right")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(theme.tertiaryText)
                .offset(x: hovering ? 2 : 0)
        }
    }
}
