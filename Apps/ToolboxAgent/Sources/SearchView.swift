import AppKit
import SwiftUI

/// 全局搜索：模块 / 文本模板 / 快速启动项 / 常用操作。
/// 键盘：↑↓ 选择、Enter 打开、Esc 返回；输入即过滤。
struct SearchView: View {
    @ObservedObject var model: PanelModel
    @ObservedObject var store: PasteStore
    @ObservedObject var launcherStore: LauncherStore
    @ObservedObject var pluginStore: PluginStore
    let theme: ThemeTokens
    let actions: PanelActions
    let onClose: () -> Void

    @State private var selection = 0

    @FocusState private var focused: Bool

    private let templateTint = Color(hex: 0xF0568C)
    private let launcherTint = Color(hex: 0x2BB3D6)

    /// 搜索同时匹配原文与本地化显示文案：英文界面可按英文名找到内置模块/命令，中文原文仍可搜到。
    static func searchMatches(_ text: String, query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return true }
        if text.lowercased().contains(term) { return true }
        let translated = L10n.t(text).lowercased()
        return translated != text.lowercased() && translated.contains(term)
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, 12)
                .padding(.top, 9)
                .padding(.bottom, 8)

            if results.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 20, weight: .regular))
                        .foregroundStyle(theme.tertiaryText)
                    Text("没有匹配项")
                        .font(.system(size: 11, weight: .medium, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                    Text("试试模块名、模板内容、插件动作或网址")
                        .font(.system(size: 9.5, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                                resultRow(result, index: index)
                                    .id(index)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 6)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: selection) { _, newValue in
                        withAnimation(.easeOut(duration: 0.1)) {
                            proxy.scrollTo(newValue, anchor: .center)
                        }
                    }
                }
            }

            hintBar
        }
        .onAppear {
            actions.becomeKey()
            DispatchQueue.main.async { focused = true }
        }
        .onChange(of: model.searchQuery) { _, _ in
            selection = 0
        }
        .onChange(of: results.count) { _, count in
            if selection >= count {
                selection = max(0, count - 1)
            }
        }
    }

    // MARK: 输入框

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.tertiaryText)

            TextField("搜索模板、启动项、模块…", text: $model.searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: theme.fontDesign))
                .foregroundStyle(theme.primaryText)
                .focused($focused)
                .onSubmit { activateSelected() }
                .onKeyPress(.upArrow) {
                    move(-1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    move(1)
                    return .handled
                }
                .onKeyPress(.escape) {
                    onClose()
                    return .handled
                }

            if !model.searchQuery.isEmpty {
                Button {
                    model.searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.tertiaryText)
                }
                .buttonStyle(.plain)
                .help("清空")
            }

            KeyCap(text: "esc", theme: theme)
        }
        .padding(.horizontal, 9)
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(theme.fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(focused ? theme.accent.opacity(0.55) : theme.cardBorder, lineWidth: focused ? 1 : 0.5)
        )
        .animation(.easeOut(duration: 0.15), value: focused)
    }

    // MARK: 结果行

    private func resultRow(_ result: SearchResult, index: Int) -> some View {
        Button {
            selection = index
            activate(result)
        } label: {
            HStack(spacing: 8) {
                IconTile(symbol: result.symbol, tint: result.tint, theme: theme, size: 24)

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: result.title)
                        .font(.system(size: 11.5, weight: .semibold, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)
                    Text(verbatim: result.subtitle)
                        .font(.system(size: 9.5, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                Text(verbatim: result.hint)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.tertiaryText)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(index == selection ? theme.accent.opacity(0.14) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(index == selection ? theme.accent.opacity(0.30) : Color.clear, lineWidth: 0.6)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { selection = index }
        }
    }

    // MARK: 底部提示

    private var hintBar: some View {
        HStack(spacing: 8) {
            hint("↑↓", "选择")
            hint("↵", "打开")
            Spacer(minLength: 0)
            Text(L10n.format("%lld 项", results.count))
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.tertiaryText)
        }
        .font(.system(size: 9, design: theme.fontDesign))
        .foregroundStyle(theme.tertiaryText)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .overlay(alignment: .top) {
            HairlineDivider(theme: theme)
        }
    }

    private func hint(_ keys: String, _ label: String) -> some View {
        HStack(spacing: 3) {
            KeyCap(text: keys, theme: theme)
            Text(label)
        }
    }

    // MARK: 搜索

    private struct SearchResult {
        enum Action {
            case module(ModuleKind)
            case template(TextTemplate)
            case launcher(LauncherEntry)
            case plugin(pluginID: String, pageID: String?)
            case nativePage(String, String)
            case cycleTheme
            case settings
            case collapse
        }

        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let tint: Color
        let hint: String
        let action: Action
    }

    /// 展平某个模块页内的嵌套动作（sequence / branch），深度上限与清单校验一致（<=5）。
    private func flattenedActions(in actions: [PluginAction], depth: Int = 0) -> [PluginAction] {
        guard depth <= 5 else { return [] }
        return actions.flatMap { action in
            [action]
                + flattenedActions(in: action.steps ?? [], depth: depth + 1)
                + flattenedActions(in: action.thenActions ?? [], depth: depth + 1)
                + flattenedActions(in: action.elseActions ?? [], depth: depth + 1)
        }
    }

    /// 动作结果 ID 带上页面作用域：清单允许不同模块页复用相同 action id，搜索里不能再撞 ID。
    private func actionResultID(pluginID: String, pageID: String?, actionID: String) -> String {
        if let pageID {
            return "plugin-\(pluginID)-page-\(pageID)-action-\(actionID)"
        }
        return "plugin-\(pluginID)-action-\(actionID)"
    }

    private var results: [SearchResult] {
        let query = model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        func matches(_ text: String) -> Bool {
            Self.searchMatches(text, query: query)
        }

        var items: [SearchResult] = []

        for module in ModuleKind.allCases {
            guard model.isModuleEnabled(module) || model.isManagingModules else { continue }
            guard matches(module.title) || matches(module.homeSubtitle) else { continue }
            items.append(
                SearchResult(
                    id: "module-\(module.rawValue)",
                    title: L10n.t(module.title),
                    subtitle: L10n.t(module.homeSubtitle),
                    symbol: module.symbol,
                    tint: model.home.tint(module),
                    hint: L10n.t("进入"),
                    action: .module(module)
                )
            )
        }

        for template in store.sortedTemplates {
            guard matches(template.title) || matches(template.content) else { continue }
            let preview = template.content
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespaces)
            items.append(
                SearchResult(
                    id: "template-\(template.id.uuidString)",
                    title: template.title,
                    subtitle: String(preview.prefix(60)),
                    symbol: "doc.text.fill",
                    tint: templateTint,
                    hint: L10n.t("粘贴"),
                    action: .template(template)
                )
            )
        }

        for entry in launcherStore.sortedEntries {
            guard matches(entry.name) || matches(entry.target) else { continue }
            items.append(
                SearchResult(
                    id: "launcher-\(entry.id.uuidString)",
                    title: entry.name,
                    subtitle: entry.target,
                    symbol: entry.target.hasPrefix("/") ? "folder.fill" : "globe",
                    tint: launcherTint,
                    hint: L10n.t("打开"),
                    action: .launcher(entry)
                )
            )
        }

        for plugin in pluginStore.sortedPlugins(pluginStore.enabledPlugins) {
            let hasDeclarativePage = !plugin.manifest.actions.isEmpty || plugin.manifest.layout != nil
            if hasDeclarativePage, matches(plugin.manifest.name) || matches(plugin.manifest.description ?? "") {
                items.append(
                    SearchResult(
                        id: "plugin-\(plugin.id)",
                        title: plugin.manifest.name,
                        subtitle: plugin.manifest.description ?? L10n.t("插件"),
                        symbol: plugin.manifest.displayIcon,
                        tint: Color(hexValue: plugin.manifest.displayTintHex),
                        hint: L10n.t("打开"),
                        action: .plugin(pluginID: plugin.id, pageID: nil)
                    )
                )
            }

            // 空搜索只列插件本身，避免首屏被动作撑爆
            guard !query.isEmpty else { continue }
            // 插件自带模块/页面
            for page in plugin.manifest.modules ?? [] {
                guard matches(page.title) || matches(plugin.manifest.name) else { continue }
                items.append(
                    SearchResult(
                        id: "plugin-\(plugin.id)-page-\(page.id)",
                        title: "\(plugin.manifest.name) · \(page.title)",
                        subtitle: page.subtitle ?? L10n.t("插件模块"),
                        symbol: page.icon ?? plugin.manifest.displayIcon,
                        tint: Color(hexValue: page.tint ?? plugin.manifest.displayTintHex),
                        hint: L10n.t("打开"),
                        action: .plugin(pluginID: plugin.id, pageID: page.id)
                    )
                )
            }

            // 原生插件模块
            for native in plugin.manifest.native?.modules ?? [] {
                guard matches(native.title) || matches(plugin.manifest.name) else { continue }
                items.append(
                    SearchResult(
                        id: "plugin-\(plugin.id)-native-\(native.id)",
                        title: "\(plugin.manifest.name) · \(native.title)",
                        subtitle: native.subtitle ?? L10n.t("原生模块"),
                        symbol: native.icon ?? plugin.manifest.displayIcon,
                        tint: Color(hexValue: native.tint ?? plugin.manifest.displayTintHex),
                        hint: L10n.t("打开"),
                        action: .nativePage(plugin.id, native.id)
                    )
                )
            }

            // 动作标题独立匹配，不能被插件名/描述的过滤挡住。
            // 根页面动作 + 各模块页动作都进搜索；ID 带页面作用域保证全局唯一，
            // 选中后进入动作所属页面——搜索只负责导航，不会自动执行动作（文案如实说明）。
            let actionGroups: [(pageID: String?, pageTitle: String?, actions: [PluginAction])] =
                [(nil, nil, plugin.manifest.allActions)]
                + (plugin.manifest.modules ?? []).map { page in
                    (page.id, page.title, flattenedActions(in: page.actions))
                }
            for group in actionGroups {
                for action in group.actions {
                    guard matches(plugin.manifest.name) || matches(action.title) else { continue }
                    let title: String
                    if let pageTitle = group.pageTitle {
                        title = "\(plugin.manifest.name) · \(pageTitle) · \(action.title)"
                    } else {
                        title = "\(plugin.manifest.name) · \(action.title)"
                    }
                    items.append(
                        SearchResult(
                            id: actionResultID(pluginID: plugin.id, pageID: group.pageID, actionID: action.id),
                            title: title,
                            subtitle: group.pageID == nil
                                ? L10n.t("打开插件（不会自动执行）")
                                : L10n.t("打开插件页面（不会自动执行）"),
                            symbol: action.systemImage ?? plugin.manifest.displayIcon,
                            tint: Color(hexValue: plugin.manifest.displayTintHex),
                            hint: L10n.t("打开"),
                            action: .plugin(pluginID: plugin.id, pageID: group.pageID)
                        )
                    )
                }
            }
        }

        let actionsList: [(String, String, String, SearchResult.Action)] = [
            ("切换主题", "扁平化 / 毛玻璃 / 自定义", "paintpalette.fill", .cycleTheme),
            ("打开设置", "主题 · 外观 · AI 设置", "gearshape.fill", .settings),
            ("收起面板", "收成 56pt 悬浮球", "chevron.up", .collapse),
        ]
        for item in actionsList where matches(item.0) || matches(item.1) {
            items.append(
                SearchResult(
                    id: "action-\(item.0)",
                    title: L10n.t(item.0),
                    subtitle: L10n.t(item.1),
                    symbol: item.2,
                    tint: theme.accent,
                    hint: L10n.t("执行"),
                    action: item.3
                )
            )
        }

        // 前缀命中优先
        if !query.isEmpty {
            items.sort { lhs, rhs in
                let lPrefix = lhs.title.lowercased().hasPrefix(query)
                let rPrefix = rhs.title.lowercased().hasPrefix(query)
                if lPrefix != rPrefix { return lPrefix }
                return lhs.title.count < rhs.title.count
            }
        }
        return Array(items.prefix(18))
    }

    private func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        let next = selection + delta
        selection = min(max(next, 0), results.count - 1)
    }

    private func activateSelected() {
        guard results.indices.contains(selection) else { return }
        activate(results[selection])
    }

    private func activate(_ result: SearchResult) {
        switch result.action {
        case .module(let module):
            model.isSearching = false
            model.activePluginID = nil
            model.activePluginPageID = nil
            model.activeNativeModuleID = nil
            withAnimation(.easeOut(duration: 0.16)) {
                model.activeModule = module
            }
        case .template(let template):
            onClose()
            actions.insertTemplate(template)
        case .launcher(let entry):
            let outcome = LauncherTarget.open(entry.target)
            switch outcome {
            case .opened:
                // 只有系统接受打开请求后才更新“最近使用”。
                launcherStore.touch(id: entry.id)
                onClose()
            case .empty, .unrecognized, .rejected:
                model.setStatus(outcome.failureMessage ?? "无法识别该地址")
            }
        case .plugin(let pluginID, let pageID):
            model.isSearching = false
            pluginStore.markUsed(pluginID)
            withAnimation(.easeOut(duration: 0.16)) {
                model.activePluginID = pluginID
                model.activePluginPageID = pageID
                model.activeNativeModuleID = nil
                model.activeModule = nil
            }
            onClose()
        case .nativePage(let pluginID, let moduleID):
            model.isSearching = false
            pluginStore.markUsed(pluginID)
            withAnimation(.easeOut(duration: 0.16)) {
                model.activePluginID = pluginID
                model.activeNativeModuleID = moduleID
                model.activePluginPageID = nil
                model.activeModule = nil
            }
            onClose()
        case .cycleTheme:
            actions.cycleTheme()
        case .settings:
            onClose()
            actions.openMainApp()
        case .collapse:
            onClose()
            actions.toggleForm()
        }
    }
}
