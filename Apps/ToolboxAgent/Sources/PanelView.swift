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

/// 预览态：离屏渲染里 NSVisualEffectView 不可用，用半透明白近似毛玻璃。
struct SimulatedFrostedBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [
                    Color.adaptive(light: Color.white.opacity(0.34), dark: Color.white.opacity(0.12)),
                    Color.adaptive(light: Color.white.opacity(0.16), dark: Color.white.opacity(0.05)),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [Color.adaptive(light: Color.white.opacity(0.22), dark: Color.white.opacity(0.08)), Color.clear],
                center: .init(x: 0.18, y: 0.02),
                startRadius: 2,
                endRadius: 300
            )
        }
    }
}

struct PanelView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var store: PasteStore
    @ObservedObject var launcherStore: LauncherStore
    @ObservedObject var alarmStore: AlarmStore = AlarmStore.shared
    var aiStore: AIChatStore = .shared
    @ObservedObject var pluginStore: PluginStore = .shared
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
                        BallView(theme: theme, actions: actions, isPreview: isPreview,
                                 modules: model.home.modules.filter(model.isModuleEnabled),
                                 selection: model.wheelSelection, tucked: proxy.size.width < 30)
                    } else {
                        ExpandedView(
                            model: model,
                            store: store,
                            launcherStore: launcherStore,
                            alarmStore: alarmStore,
                            aiStore: aiStore,
                            pluginStore: pluginStore,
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
        .environment(\.locale, L10n.locale)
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
                    SimulatedFrostedBackground()
                } else {
                    VisualEffectBackground(material: material)
                }
            }

            if let tint = theme.panelTint {
                Rectangle().fill(tint)
            }

        }
        .opacity(theme.opacity)
    }
}

// MARK: - 悬浮球（收起态：窗口徽标）

/// 收起后不再是圆形球，而是一枚「小窗口徽标」：统一 2×2 窗格图标，
/// 按主题呈现不同材质——扁平化纯色、毛玻璃质感、自定义渐变高光。
struct BallView: View {
    let theme: ThemeTokens
    let actions: PanelActions
    var isPreview: Bool = false

    var modules: [ModuleKind] = []
    var selection: ModuleKind?
    var tucked = false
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
            if tucked {
                Capsule().fill(theme.accent).frame(width: 4, height: 24)
            } else {
                glyph
            }
        }
        .frame(width: tucked ? BallDock.handle : size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(borderColor, lineWidth: borderWidth))
        .contentShape(shape)
        .animation(.spring(response: 0.24, dampingFraction: 0.72), value: hovering)
        .onHover { inside in
            hovering = inside
            actions.ballHover(inside)
        }
        .contextMenu {
            ForEach(modules) { kind in
                Button { actions.openModule(kind) } label: {
                    Label(L10n.t(kind.title), systemImage: kind.symbol)
                }
            }
            Divider()
            Button("展开面板") { actions.toggleForm() }
            Button("切换主题") { actions.cycleTheme() }
            Button("打开设置…") { actions.openMainApp() }
            Divider()
            Button("退出工具箱") { actions.quit() }
        }
        .help(L10n.t(selection?.title ?? "滚轮选模块 · 点击打开 · 右键更多"))
    }

    // MARK: 材质

    @ViewBuilder
    private var background: some View {
        switch theme.kind {
        case .flat:
            theme.accent
        case .custom:
            Rectangle().fill(theme.accentFill)
        case .frosted:
            if isPreview {
                SimulatedFrostedBackground()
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
        case .frosted:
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
        Image(systemName: selection?.symbol ?? theme.ballSymbol)
            .font(.system(size: size * 0.38, weight: .bold))
            .foregroundStyle(theme.kind == .frosted ? theme.accent : Color.white)
            .shadow(
                color: theme.kind == .frosted ? Color.white.opacity(0.45) : Color.black.opacity(0.28),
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
        case .frosted:
            return Color.white.opacity(0.55)
        case .custom:
            return Color.white.opacity(0.35)
        }
    }

    private var borderWidth: CGFloat {
        theme.kind == .frosted ? 0.8 : 0.6
    }
}

// MARK: - 展开面板

struct ExpandedView: View {
    @StateObject private var reorder = ModuleReorder()
    @ObservedObject var model: PanelModel
    @ObservedObject var store: PasteStore
    @ObservedObject var launcherStore: LauncherStore
    @ObservedObject var alarmStore: AlarmStore = AlarmStore.shared
    var aiStore: AIChatStore = .shared
    @ObservedObject var pluginStore: PluginStore = .shared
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
        .disabled(model.pendingTemplate != nil)
        .overlay {
            if let plan = model.pendingTemplate {
                Color.black.opacity(0.20)
                TemplateFillView(plan: plan, actions: actions) { model.pendingTemplate = nil }
            }
        }
        .onChange(of: pluginStore.enabledIDs) { _, _ in
            if let id = model.activePluginID, !pluginStore.isEnabled(id) {
                model.activePluginID = nil
                model.activePluginPageID = nil
                model.activeNativeModuleID = nil
            }
        }
    }

    // MARK: 头部

    private var activePluginPage: PluginModule? {
        guard let pluginID = model.activePluginID,
              let pageID = model.activePluginPageID,
              let plugin = pluginStore.plugin(id: pluginID) else { return nil }
        return plugin.manifest.modules?.first { $0.id == pageID }
    }

    private var activeNativeModule: NativeModuleSpec? {
        guard let pluginID = model.activePluginID,
              let moduleID = model.activeNativeModuleID,
              let plugin = pluginStore.plugin(id: pluginID) else { return nil }
        return plugin.manifest.native?.modules.first { $0.id == moduleID }
    }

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
            } else if let pluginID = model.activePluginID,
                      pluginStore.isEnabled(pluginID),
                      let plugin = pluginStore.plugin(id: pluginID) {
                let page = activePluginPage
                let native = activeNativeModule
                IconActionButton(
                    symbol: "chevron.left",
                    theme: theme,
                    size: 28,
                    help: "返回模块列表"
                ) {
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.activePluginID = nil
                        model.activePluginPageID = nil
                        model.activeNativeModuleID = nil
                    }
                }

                IconTile(
                    symbol: native?.icon ?? page?.icon ?? plugin.manifest.displayIcon,
                    tint: Color(hexValue: native?.tint ?? page?.tint ?? plugin.manifest.displayTintHex),
                    theme: theme,
                    size: 30
                )

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: native?.title ?? page?.title ?? plugin.manifest.name)
                        .font(.system(size: 14, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                    Text(verbatim: native != nil ? L10n.format("原生模块 · %@", plugin.manifest.name) : (page == nil ? L10n.format("插件 · v%@", plugin.manifest.version) : L10n.format("模块 · %@", plugin.manifest.name)))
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

                IconTile(symbol: module.symbol, tint: model.home.tint(module), theme: theme, size: 30)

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
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if !model.isSearching, model.activeModule == nil, model.activePluginID == nil {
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
            // 收起箭头保持一步直达：不套二级菜单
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
        let builtin = ModuleKind.allCases.filter { model.isModuleEnabled($0) }.count
        let plugins = pluginStore.enabledPlugins.count
        let count = builtin + plugins
        if model.theme.panelSize.width < 390 {
            return L10n.format("%lld 个已就绪 · 点击进入", count)
        }
        return L10n.format("%lld 个模块 / 插件已就绪 · 点击卡片进入", count)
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
                    pluginStore: pluginStore,
                    theme: theme,
                    actions: actions
                ) {
                    closeSearch()
                }
                .transition(.opacity)
            } else if let pluginID = model.activePluginID,
                      pluginStore.isEnabled(pluginID),
                      let plugin = pluginStore.plugin(id: pluginID) {
                Group {
                if let native = activeNativeModule {
                    NativePluginContainer(
                        installed: plugin,
                        module: native,
                        theme: theme,
                        model: model,
                        isTrusted: pluginStore.isTrusted(plugin.id),
                        onNotify: { model.setStatus($0) }
                    )
                    // 稳定身份：不含 theme，切主题只更新插件上下文、不销毁原生模块（保留未保存状态 / 运行任务）。
                    .id("\(plugin.id)-native-\(native.id)-\(pluginStore.isTrusted(plugin.id) ? "trusted" : "untrusted")")
                    .onDisappear {
                        // 关闭 / 切换 / 停用 / 撤销信任前通知宿主释放该模块上下文（幂等）。
                        MainActor.assumeIsolated {
                            NativePluginHost.didCloseModule(pluginID: plugin.id, moduleID: native.id)
                        }
                        actions.resignKey()
                    }
                } else {
                    PluginRunnerView(
                        manifest: plugin.manifest,
                        theme: theme,
                        actions: actions,
                        pluginDirectory: plugin.directory,
                        isTrusted: pluginStore.isTrusted(plugin.id),
                        pageID: model.activePluginPageID,
                        onNotify: { model.setStatus($0) },
                        onUsed: { pluginStore.markUsed(plugin.id) }
                    )
                    .id("\(plugin.id)-\(model.activePluginPageID ?? "main")")
                    .onDisappear { actions.resignKey() }
                }
                }
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .offset(y: 8)),
                        removal: .opacity
                    )
                )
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
        .animation(.easeOut(duration: 0.16), value: model.activePluginID)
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
            ? model.home.modules
            : model.home.modules.filter { model.isModuleEnabled($0) }
        let visiblePlugins = model.isManagingModules
            ? pluginStore.plugins.sorted {
                $0.manifest.name.localizedStandardCompare($1.manifest.name) == .orderedAscending
            }
            : pluginStore.sortedPlugins(pluginStore.enabledPlugins)
        let pluginEntries: [PluginGridEntry] = visiblePlugins.flatMap { plugin in
            var entries: [PluginGridEntry] = []
            if model.isManagingModules || !plugin.manifest.actions.isEmpty || plugin.manifest.layout != nil {
                entries.append(PluginGridEntry(id: plugin.id, plugin: plugin, module: nil, nativeModule: nil))
            }
            if !model.isManagingModules {
                for module in plugin.manifest.modules ?? [] {
                    entries.append(PluginGridEntry(
                        id: "\(plugin.id)-\(module.id)",
                        plugin: plugin,
                        module: module,
                        nativeModule: nil
                    ))
                }
                for native in plugin.manifest.native?.modules ?? [] {
                    entries.append(PluginGridEntry(
                        id: "\(plugin.id)-native-\(native.id)",
                        plugin: plugin,
                        module: nil,
                        nativeModule: native
                    ))
                }
            }
            return entries
        }

        // 7–9 个时压缩卡片高度，尽量一屏放下；更多时回落到滚动
        let totalCount = visibleModules.count + pluginEntries.count
        let rows = max(1, Int(ceil(Double(totalCount) / Double(columnCount))))
        let availableHeight = max(theme.panelSize.height - 100, 220)
        let dynamicHeight = (availableHeight - columnSpacing * CGFloat(rows - 1)) / CGFloat(rows)
        let gridCardHeight = min(cardHeight, max(104, dynamicHeight))
        let compactCard = gridCardHeight < 112

        if visibleModules.isEmpty && visiblePlugins.isEmpty {
            emptyState
        } else {
            // 正方形面板下用 3×2 铺满，比例更接近方块；窄面板仍用 2 列滚动
            ScrollView {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: columnSpacing),
                        count: columnCount
                    ),
                    spacing: columnSpacing
                ) {
                    ForEach(visibleModules) { module in
                        ModuleCardView(
                            module: module,
                            tint: model.home.tint(module),
                            pinned: model.home.pinned.contains(module.moduleID),
                            theme: theme,
                            compact: compactCard,
                            isManaging: model.isManagingModules,
                            isEnabled: model.isModuleEnabled(module),
                            badge: badge(for: module),
                            action: { activateModule(module) }
                        )
                        .frame(height: gridCardHeight)
                        .overlay {
                            if reorder.target == module, let source = reorder.source, source != module {
                                let sameGroup = model.home.pinned.contains(module.moduleID) == model.home.pinned.contains(source.moduleID)
                                RoundedRectangle(cornerRadius: theme.cardRadius)
                                    .strokeBorder(sameGroup ? theme.accent : Color.orange, lineWidth: 2)
                                    .allowsHitTesting(false)
                            }
                        }
                        .opacity(reorder.source == module ? 0.82 : 1)
                        .offset(reorder.source == module ? reorder.delta : .zero)
                        .overlay {
                            ModuleDragHandle(session: reorder, kind: module,
                                             click: { activateModule(module) }, move: { actions.moveModule($0, $1) })
                        }
                        .zIndex(reorder.source == module ? 2 : 0)
                        .contextMenu {
                            Button(L10n.t(model.home.pinned.contains(module.moduleID) ? "取消置顶" : "置顶")) {
                                actions.togglePin(module)
                            }
                        }
                    }

                    ForEach(pluginEntries) { entry in
                        let plugin = entry.plugin
                        PluginCardView(
                            title: entry.nativeModule?.title ?? entry.module?.title ?? plugin.manifest.name,
                            subtitle: entry.nativeModule?.subtitle ?? entry.module?.subtitle ?? plugin.manifest.description,
                            symbol: entry.nativeModule?.icon ?? entry.module?.icon ?? plugin.manifest.displayIcon,
                            tintHex: entry.nativeModule?.tint ?? entry.module?.tint ?? plugin.manifest.displayTintHex,
                            badge: entry.module != nil || entry.nativeModule != nil
                                ? L10n.format("模块 · %@", plugin.manifest.name)
                                : L10n.format("插件 · v%@", plugin.manifest.version),
                            theme: theme,
                            compact: compactCard,
                            isManaging: model.isManagingModules,
                            isEnabled: pluginStore.isEnabled(plugin.id)
                        ) {
                            if model.isManagingModules {
                                pluginStore.setEnabled(plugin.id, !pluginStore.isEnabled(plugin.id))
                            } else {
                                pluginStore.markUsed(plugin.id)
                                withAnimation(.easeOut(duration: 0.16)) {
                                    model.activePluginID = plugin.id
                                    model.activePluginPageID = entry.module?.id
                                    model.activeNativeModuleID = entry.nativeModule?.id
                                    model.activeModule = nil
                                }
                            }
                        }
                        .frame(height: gridCardHeight)
                        .contextMenu {
                            if !model.isManagingModules, entry.module == nil, entry.nativeModule == nil {
                                Button(pluginStore.isPinned(plugin.id) ? "取消置顶" : "置顶") {
                                    pluginStore.togglePinned(plugin.id)
                                }
                            }
                        }
                    }

                    let totalVisible = visibleModules.count + pluginEntries.count
                    if totalVisible % columnCount != 0 {
                        ForEach(0..<(columnCount - totalVisible % columnCount), id: \.self) { _ in
                            Color.clear
                                .frame(height: gridCardHeight)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }
            // 面板里不显示常驻滚动条（避免右侧白条），滚动本身照常可用
            .scrollIndicators(.never)
        }
    }

    private func activateModule(_ module: ModuleKind) {
        if model.isManagingModules {
            actions.setModuleEnabled(module, !model.isModuleEnabled(module))
        } else {
            withAnimation(.easeOut(duration: 0.16)) { model.activeModule = module }
        }
    }

    private var columnCount: Int {
        model.theme.panelSize.width >= 420 ? 3 : 2
    }

    private var columnSpacing: CGFloat {
        columnCount == 3 ? 8 : 10
    }

    private var cardHeight: CGFloat {
        columnCount == 3 ? 146 : 138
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

    /// 卡片底部的小标签：给每个模块一点「活数据」，卡片不至于空荡。
    private func badge(for module: ModuleKind) -> String {
        switch module {
        case .paste:
            return L10n.format("%lld 条模板", store.templates.count)
        case .launcher:
            return L10n.format("%lld 个启动项", launcherStore.entries.count)
        case .calculator:
            return "本地运算"
        case .timer:
            return "秒表 · 倒计时"
        case .alarm:
            let enabled = alarmStore.alarms.filter { $0.isEnabled }.count
            return enabled == 0 ? "暂无闹钟" : L10n.format("%lld 个已开启", enabled)
        case .ai:
            return model.hasAPIKey ? "Key 已配置" : "待配置 Key"
        }
    }

    @ViewBuilder
    private func detail(_ module: ModuleKind) -> some View {
        switch module {
        case .paste:
            PasteModuleView(
                store: store,
                theme: theme,
                onPaste: actions.insertTemplate,
                onNotify: { model.setStatus($0) }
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
            CalculatorView(theme: theme, onBecomeKey: actions.becomeKey, history: model.calculationHistory)
        case .timer:
            TimerView(theme: theme, onBecomeKey: actions.becomeKey)
        case .alarm:
            AlarmView(
                store: alarmStore,
                theme: theme,
                onNotify: { model.setStatus($0) },
                onHideForPicker: actions.hidePanel,
                onShow: actions.showPanel
            )
        case .ai:
            AIChatView(theme: theme, store: aiStore)
        }
    }

    // MARK: 底部

    private var footerHint: String {
        if model.activePluginID != nil {
            return "插件"
        }
        switch model.activeModule {
        case .paste: return "拖动标题移动 · 点「粘贴」插入模板"
        case .launcher: return "拖动标题移动 · 点条目打开"
        case .calculator: return "点击结果复制 · 选择历史记录回填算式"
        case .timer: return "拖动标题移动 · 面板收起后继续计时"
        case .alarm: return "拖动标题移动 · 到点从右上角滑入提醒"
        case .ai: return "Enter 发送 · ⇧Enter 换行"
        default: return "拖动卡片排序 · 拖动标题移动"
        }
    }

    private var footer: some View {
        HStack(spacing: 7) {
            StatusDot(color: model.accessibilityGranted ? theme.accent : Color(hex: 0xF59E0B))
            Text(model.statusText ?? footerHint)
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
    let tint: Color
    let pinned: Bool
    let theme: ThemeTokens
    var compact: Bool = false
    let isManaging: Bool
    let isEnabled: Bool
    let badge: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            stackedContent
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .cardSurface(theme, glow: theme.cardGlow ? tint : nil)
        .opacity(isManaging && !isEnabled ? 0.55 : 1)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .help(isManaging ? "点击开启 / 关闭该模块" : module.title)
    }

    private var stackedContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                IconTile(symbol: module.symbol, tint: tint, theme: theme, size: compact ? 28 : 34)
                Spacer(minLength: 0)
                trailingAccessory
            }

            Spacer(minLength: compact ? 3 : 8)

            Text(module.title)
                .font(.system(size: 13.5, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)

            Text(module.homeSubtitle)
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(compact ? 1 : 2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            Spacer(minLength: compact ? 3 : 6)

            Text(badge)
                .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
        }
    }

    @ViewBuilder
    private var trailingAccessory: some View {
        if isManaging {
            Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(isEnabled ? theme.accent : theme.tertiaryText)
        } else if pinned {
            Image(systemName: "pin.fill").font(.system(size: 11)).foregroundStyle(tint)
        } else {
            Image(systemName: "chevron.right")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(theme.tertiaryText)
                .offset(x: hovering ? 2 : 0)
        }
    }
}

// MARK: - 插件卡片

private struct PluginGridEntry: Identifiable {
    let id: String
    let plugin: PluginStore.InstalledPlugin
    let module: PluginModule?
    let nativeModule: NativeModuleSpec?
}

private struct PluginCardView: View {
    let title: String
    let subtitle: String?
    let symbol: String
    let tintHex: String
    let badge: String
    let theme: ThemeTokens
    var compact: Bool = false
    let isManaging: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    IconTile(
                        symbol: symbol,
                        tint: Color(hexValue: tintHex),
                        theme: theme,
                        size: 34
                    )
                    Spacer(minLength: 0)
                    if isManaging {
                        Image(systemName: isEnabled ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isEnabled ? theme.accent : theme.tertiaryText)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(theme.tertiaryText)
                    }
                }

                Spacer(minLength: compact ? 3 : 8)

                Text(title)
                    .font(.system(size: 13.5, weight: .semibold, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .lineLimit(1)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(compact ? 1 : 2)
                        .padding(.top, 2)
                }

                Spacer(minLength: compact ? 3 : 6)

                HStack(spacing: 4) {
                    Image(systemName: "puzzlepiece.extension")
                        .font(.system(size: 8.5))
                    Text(badge)
                        .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                }
                .foregroundStyle(theme.tertiaryText)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .cardSurface(theme, glow: theme.cardGlow ? Color(hexValue: tintHex) : nil)
        .opacity(isManaging && !isEnabled ? 0.55 : 1)
        .help(isManaging ? "点击开启 / 关闭该插件" : title)
    }
}
