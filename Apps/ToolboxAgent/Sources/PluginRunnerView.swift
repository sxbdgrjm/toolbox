import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// 通用插件运行器：按 manifest 渲染输入字段与动作，不执行插件的任意代码。
struct PluginRunnerView: View {
    let manifest: PluginManifest
    let theme: ThemeTokens
    let actions: PanelActions
    var pluginDirectory: URL? = nil
    var isTrusted: Bool = false
    var pageID: String? = nil
    var onNotify: (String) -> Void = { _ in }
    var onUsed: (() -> Void)? = nil

    @State private var values: [String: String] = [:]
    @State private var output = ""
    @State private var outputFormat: PluginAction.Output = .text
    @State private var runningActionID: String?
    @State private var activeActionID: String?
    @State private var errorText: String?
    @State private var didLoadStoredValues = false
    @State private var persistTask: Task<Void, Never>?
    @State private var savedSecrets: [String: String] = [:]
    @State private var activeHTTPTask: URLSessionDataTask?

    private static let speechSynthesizer = AVSpeechSynthesizer()

    private var activePage: PluginModule? {
        guard let pageID else { return nil }
        return manifest.modules?.first { $0.id == pageID }
    }

    private var pageFields: [PluginField] { activePage?.fields ?? manifest.fields }
    private var pageActions: [PluginAction] { activePage?.actions ?? manifest.actions }
    private var pageLayout: PluginLayout? { activePage?.layout ?? manifest.layout }
    private var pageTitle: String { activePage?.title ?? manifest.name }
    private var pageDescription: String? { activePage?.subtitle ?? manifest.description }
    private var pageTintHex: String { activePage?.tint ?? manifest.displayTintHex }
    private var pageValuesFileName: String { pageID.map { "values-\($0).json" } ?? "values.json" }

    private var tint: Color { Color(hexValue: pageTintHex) }

    private var pluginDirectoryPath: String {
        pluginDirectory?.path
            ?? PluginStore.defaultDirectory.appendingPathComponent(manifest.id).path
    }

    private var pluginOutputPath: String {
        URL(fileURLWithPath: pluginDirectoryPath, isDirectory: true)
            .appendingPathComponent("output", isDirectory: true)
            .path
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if !manifest.permissions.isEmpty {
                    Text(L10n.format("权限：%@", L10n.translate(manifest.permissionSummary)))
                        .font(.system(size: 9.5, design: theme.fontDesign))
                        .foregroundStyle(theme.tertiaryText)
                }

                if isTrusted {
                    Text("完全信任模式：文件路径 / 本机网络 / Shell 确认已放开")
                        .font(.system(size: 9.5, weight: .medium, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: 0xFF9F0A))
                }

                if let layout = pageLayout {
                    renderLayout(layout)
                    if !missingLayoutFields.isEmpty {
                        missingFieldsCard
                    }
                    if !layoutHasOutput(layout), !output.isEmpty {
                        outputCard
                    }
                } else {
                    if let description = pageDescription, !description.isEmpty {
                        Text(verbatim: description)
                            .font(.system(size: 10.5, design: theme.fontDesign))
                            .foregroundStyle(theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if !pageFields.isEmpty {
                        fieldsCard
                    }

                    actionsCard

                    if !output.isEmpty {
                        outputCard
                    }
                }

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: 0xD7263D))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
        }
        .scrollIndicators(.never)
        .onAppear(perform: loadDefaults)
        .onChange(of: values) { _, _ in schedulePersist() }
        .onDisappear {
            persistTask?.cancel()
            persistValues()
            activeHTTPTask?.cancel()
            activeHTTPTask = nil
        }
    }

    // MARK: 布局

    private func renderLayout(_ layout: PluginLayout) -> AnyView {
        AnyView(layoutContent(layout).padding(CGFloat(layout.padding ?? 0)))
    }

    @ViewBuilder
    private func layoutContent(_ layout: PluginLayout) -> some View {
        Group {
            switch layout.type {
            case .vstack:
                VStack(alignment: .leading, spacing: layout.spacing ?? 8) {
                    layoutChildren(layout)
                }
            case .hstack:
                HStack(alignment: .center, spacing: layout.spacing ?? 8) {
                    layoutChildren(layout)
                }
            case .grid:
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: layout.spacing ?? 8),
                        count: max(layout.columns ?? 2, 1)
                    ),
                    spacing: layout.spacing ?? 8
                ) {
                    layoutChildren(layout)
                }
            case .field:
                if let field = pageFields.first(where: { $0.id == layout.field }) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: field.label)
                            .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                            .foregroundStyle(theme.secondaryText)
                        fieldInput(field)
                    }
                }
            case .button:
                if let action = Self.findAction(id: layout.action, in: pageActions) {
                    actionButton(action)
                }
            case .text:
                Text(verbatim: rendered(layout.text ?? ""))
                    .font(.system(
                        size: layout.style == "title" ? 13 : (layout.style == "caption" ? 9.5 : 10.5),
                        weight: layout.style == "title" ? .semibold : .regular,
                        design: theme.fontDesign
                    ))
                    .foregroundStyle(layout.style == "caption" ? theme.secondaryText : theme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
            case .divider:
                HairlineDivider(theme: theme)
            case .spacer:
                Spacer(minLength: layout.spacing ?? 6)
            case .output:
                if !output.isEmpty {
                    outputCard
                }
            case .image:
                Image(systemName: layout.systemImage ?? "photo")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(tint)
            }
        }
    }

    @ViewBuilder
    /// C03-02：布局按钮可以引用任意嵌套动作；按 id 递归查找，与验证器保持一致。
    private static func findAction(id: String?, in actions: [PluginAction]) -> PluginAction? {
        guard let id else { return nil }
        for action in actions {
            if action.id == id { return action }
            for list in [action.steps ?? [], action.thenActions ?? [], action.elseActions ?? []] {
                if let found = findAction(id: id, in: list) { return found }
            }
        }
        return nil
    }

    private func layoutChildren(_ layout: PluginLayout) -> some View {
        ForEach(Array((layout.children ?? []).enumerated()), id: \.offset) { _, child in
            renderLayout(child)
        }
    }

    private func layoutHasOutput(_ layout: PluginLayout) -> Bool {
        if layout.type == .output { return true }
        return (layout.children ?? []).contains(where: layoutHasOutput)
    }

    private func layoutFieldIDs(_ layout: PluginLayout) -> Set<String> {
        var ids = Set<String>()
        if layout.type == .field, let field = layout.field {
            ids.insert(field)
        }
        for child in layout.children ?? [] {
            ids.formUnion(layoutFieldIDs(child))
        }
        return ids
    }

    private var missingLayoutFields: [PluginField] {
        guard let layout = pageLayout else { return [] }
        let ids = layoutFieldIDs(layout)
        return pageFields.filter { !ids.contains($0.id) }
    }

    /// 兜底：layout 漏字段时仍补出输入框，避免字段不可填。
    private var missingFieldsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("以下字段未放入布局，已自动补在下方")
                .font(.system(size: 9.5, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
            ForEach(missingLayoutFields) { field in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: field.label)
                        .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                    fieldInput(field)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                .fill(theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
        )
    }

    // MARK: 表单

    private var fieldsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(pageFields) { field in
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: field.label)
                        .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                    fieldInput(field)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                .fill(theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
        )
    }

    @ViewBuilder
    private func fieldInput(_ field: PluginField) -> some View {
        let binding = Binding<String>(
            get: { values[field.id] ?? field.defaultValue ?? "" },
            set: { values[field.id] = $0 }
        )
        switch field.resolvedKind {
        case .select:
            Picker("", selection: binding) {
                ForEach(field.options ?? [], id: \.self) { option in
                    Text(option).tag(option)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        case .toggle:
            Toggle("", isOn: Binding(
                get: { (values[field.id] ?? field.defaultValue ?? "false").lowercased() == "true" },
                set: { values[field.id] = $0 ? "true" : "false" }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
        case .date:
            DatePicker(
                "",
                selection: Binding(
                    get: { Self.dayFormatter.date(from: binding.wrappedValue) ?? Date() },
                    set: { values[field.id] = Self.dayFormatter.string(from: $0) }
                ),
                displayedComponents: .date
            )
            .labelsHidden()
            .datePickerStyle(.compact)
        case .slider:
            HStack(spacing: 8) {
                Slider(
                    value: Binding(
                        get: {
                            let parsed = Double(binding.wrappedValue) ?? 50
                            return parsed.isFinite ? min(max(parsed, 0), 100) : 50
                        },
                        set: { newValue in
                            guard newValue.isFinite else { return }
                            values[field.id] = String(format: "%.1f", min(max(newValue, 0), 100))
                        }
                    ),
                    in: 0...100
                )
                Text(binding.wrappedValue.isEmpty ? "50.0" : binding.wrappedValue)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(theme.secondaryText)
                    .frame(width: 28, alignment: .trailing)
            }
        case .color:
            ColorPicker(
                "",
                selection: Binding(
                    get: { Color(hexValue: binding.wrappedValue.isEmpty ? "0071E3" : binding.wrappedValue) },
                    set: { values[field.id] = Self.hexString(from: $0) }
                )
            )
            .labelsHidden()
        case .textarea:
            TextEditor(text: binding)
                .font(.system(size: 11, design: theme.fontDesign))
                .frame(minHeight: 56, maxHeight: 90)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.fieldFill))
        case .secret:
            SecureField(field.placeholder ?? "", text: binding)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: theme.fontDesign))
                .padding(7)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.fieldFill))
        default:
            TextField(field.placeholder ?? "", text: binding)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: theme.fontDesign))
                .padding(7)
                .background(RoundedRectangle(cornerRadius: 7).fill(theme.fieldFill))
        }
    }

    // MARK: 动作

    private var actionsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(pageActions) { action in
                actionButton(action)
            }

        }
    }

    private func actionButton(_ action: PluginAction) -> some View {
        Button {
            guard activeActionID == nil else { return }
            activeActionID = action.id
            Task {
                defer { activeActionID = nil }
                _ = await run(action)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: action.systemImage ?? defaultSymbol(for: action.kind))
                    .font(.system(size: 10, weight: .semibold))
                Text(verbatim: action.title)
                    .font(.system(size: 11.5, weight: .semibold, design: theme.fontDesign))
                Spacer(minLength: 0)
                if runningActionID == action.id || activeActionID == action.id {
                    ProgressView().controlSize(.mini)
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(tint.gradient)
            )
        }
        .buttonStyle(.plain)
        .disabled(activeActionID != nil || runningActionID != nil)
    }

    private var displayMarkdownOutput: String {
        let limit = 50_000
        guard output.count > limit else { return output }
        return String(output.prefix(limit)) + L10n.t("\n\n…（仅显示前 50KB，可复制全部）")
    }

    private var displayOutput: String {
        let limit = 200_000
        guard output.count > limit else { return output }
        return String(output.prefix(limit)) + L10n.t("\n\n…（仅显示前 200KB，可复制全部）")
    }

    private var outputCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("输出")
                    .font(.system(size: 10, weight: .medium, design: theme.fontDesign))
                    .foregroundStyle(theme.secondaryText)
                Spacer(minLength: 0)
                Button {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(output, forType: .string)
                    onNotify(L10n.t("已复制输出"))
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)
                .help("复制输出")
            }

            if outputFormat == .markdown {
                MarkdownView(text: displayMarkdownOutput, theme: theme, fontSize: 11)
            } else {
                Text(verbatim: displayOutput)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.primaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                .fill(theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorder, lineWidth: theme.cardBorderWidth)
        )
    }

    // MARK: 执行

    private func loadDefaults() {
        var next: [String: String] = [:]
        // 先恢复用户上次输入，再用 defaultValue 补缺失字段
        if let directory = pluginDirectory,
           let data = try? Data(contentsOf: directory.appendingPathComponent(pageValuesFileName)),
           let stored = try? JSONDecoder().decode([String: String].self, from: data) {
            let allowedIDs = Set(pageFields.map(\.id))
            let secretIDs = Set(pageFields.filter { $0.resolvedKind == .secret }.map(\.id))
            next = stored.filter { allowedIDs.contains($0.key) && !secretIDs.contains($0.key) }
        }
        for field in pageFields where next[field.id] == nil {
            next[field.id] = field.defaultValue ?? ""
        }
        for field in pageFields where field.resolvedKind == .select {
            let options = field.options ?? []
            if let current = next[field.id], !options.contains(current), let first = options.first {
                next[field.id] = first
            }
        }
        for field in pageFields where field.resolvedKind == .secret {
            // P2-05：secret 按页面作用域隔离（主页面 / 模块页面各自独立 account）。
            let account = PluginStore.secretAccount(pluginID: manifest.id, fieldID: field.id, pageID: pageID)
            var presence = PluginStore.storedSecretPresence(pluginID: manifest.id, fieldID: field.id, pageID: pageID)
            if presence == nil {
                // 迁移旧版不区分页面的全局 secret：仅当本页面还没有新键时迁移一次。
                let legacyAccount = PluginStore.legacySecretAccount(pluginID: manifest.id, fieldID: field.id)
                let legacyPresence = PluginStore.legacyStoredSecretPresence(pluginID: manifest.id, fieldID: field.id)
                if legacyPresence != false, let legacy = Keychain.get(account: legacyAccount), !legacy.isEmpty {
                    if Keychain.set(legacy, account: account) {
                        presence = true
                        PluginStore.setStoredSecretPresence(true, pluginID: manifest.id, fieldID: field.id, pageID: pageID)
                        PluginStore.clearLegacySecret(pluginID: manifest.id, fieldID: field.id)
                    } else {
                        presence = legacyPresence
                    }
                } else if legacyPresence == nil {
                    presence = false
                    PluginStore.setStoredSecretPresence(false, pluginID: manifest.id, fieldID: field.id, pageID: pageID)
                } else {
                    presence = false
                    PluginStore.setStoredSecretPresence(false, pluginID: manifest.id, fieldID: field.id, pageID: pageID)
                }
            }
            guard presence != false else { continue }
            if next[field.id]?.isEmpty != false, let secret = Keychain.get(account: account) {
                next[field.id] = secret
                savedSecrets[field.id] = secret
                PluginStore.setStoredSecretPresence(true, pluginID: manifest.id, fieldID: field.id, pageID: pageID)
            }
        }
        values = next
        didLoadStoredValues = true
    }

    private func schedulePersist() {
        persistTask?.cancel()
        persistTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            persistValues()
        }
    }

    private func persistValues() {
        guard didLoadStoredValues else { return }
        let allowedIDs = Set(pageFields.map(\.id))
        let secretIDs = Set(pageFields.filter { $0.resolvedKind == .secret }.map(\.id))

        for field in pageFields where field.resolvedKind == .secret {
            let value = values[field.id] ?? ""
            let account = PluginStore.secretAccount(pluginID: manifest.id, fieldID: field.id, pageID: pageID)
            let presenceKey = PluginStore.storedSecretPresence(pluginID: manifest.id, fieldID: field.id, pageID: pageID)
            if value.isEmpty {
                // 清空输入必须真正删除旧 secret；删除失败要提示，不能假装已清空。
                if savedSecrets[field.id] != nil || presenceKey == true {
                    if PluginStore.deleteSecret(account: account) {
                        savedSecrets.removeValue(forKey: field.id)
                        PluginStore.setStoredSecretPresence(false, pluginID: manifest.id, fieldID: field.id, pageID: pageID)
                    } else {
                        errorText = L10n.t("Keychain 删除失败，旧 secret 仍可能存在，请重试")
                    }
                }
                continue
            }
            guard savedSecrets[field.id] != value else { continue }
            let saved = Keychain.set(value, account: account)
            if saved {
                savedSecrets[field.id] = value
                PluginStore.setStoredSecretPresence(true, pluginID: manifest.id, fieldID: field.id, pageID: pageID)
            } else {
                errorText = L10n.t("Keychain 保存失败（可能被系统拒绝），secret 未持久化")
            }
        }

        guard let directory = pluginDirectory else { return }
        let stored = values.filter { allowedIDs.contains($0.key) && !secretIDs.contains($0.key) }
        guard let data = try? JSONEncoder().encode(stored) else { return }
        try? data.write(to: directory.appendingPathComponent(pageValuesFileName), options: .atomic)
    }

    private func rendered(_ template: String) -> String {
        var merged = values
        merged["output"] = output
        merged["plugin_dir"] = pluginDirectoryPath
        merged["plugin_output"] = pluginOutputPath
        let needsClipboard = template.contains("{{clipboard}}")
            && manifest.permissions.contains(.clipboard)
        let clipboard = needsClipboard
            ? NSPasteboard.general.string(forType: .string)
            : nil
        return PluginTemplate.render(
            template,
            values: merged,
            clipboard: clipboard
        )
    }

    private func run(_ action: PluginAction, depth: Int = 0) async -> Bool {
        let trace = AppLog.trace(.plugin(action.kind))
        let ok = await execute(action, depth: depth, trace: trace)
        trace?.success = ok
        if Task.isCancelled { trace?.cancelled = true }
        trace?.finish()
        return ok
    }

    private func execute(_ action: PluginAction, depth: Int, trace: DiagnosticTrace?) async -> Bool {
        if depth == 0 {
            errorText = nil
            onUsed?()
        }
        guard depth <= 5 else {
            errorText = L10n.t("动作嵌套超过 5 层，已停止")
            return false
        }
        if let permission = action.requiredPermission,
           !manifest.permissions.contains(permission) {
            errorText = L10n.format("插件未声明「%@」权限，动作已拒绝执行。", L10n.t(permission.displayName))
            return false
        }

        switch action.kind {
        case .showText:
            outputFormat = .text
            output = rendered(action.text ?? "")
            return true

        case .copy:
            let text = rendered(action.text ?? "")
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            onNotify(L10n.t("已复制"))
            return true

        case .paste:
            actions.paste(rendered(action.text ?? ""))
            // C04-08：宿主粘贴是异步回调，无法在此确认真正落到目标 App；按报告要求使用“已提交”语义。
            output = L10n.t("已提交粘贴")
            onNotify(L10n.t("已提交粘贴"))
            return true

        case .openURL:
            let raw = rendered(action.url ?? "")
            guard let url = URL(string: raw) else {
                errorText = L10n.t("URL 无效")
                return false
            }
            if !isTrusted {
                guard let scheme = url.scheme?.lowercased(),
                      ["http", "https", "mailto"].contains(scheme) else {
                    errorText = L10n.t("只允许打开 http / https / mailto 链接（完全信任模式除外）")
                    return false
                }
            }
            guard NSWorkspace.shared.open(url) else {
                errorText = L10n.t("无法打开链接")
                return false
            }
            onNotify(L10n.t("已打开链接"))
            return true

        case .openPath:
            let rawPath = (rendered(action.path ?? "") as NSString).expandingTildeInPath
            let target = URL(fileURLWithPath: rawPath).standardizedFileURL
            if PluginOpenPathPolicy.requiresUserSelection(isTrusted: isTrusted) {
                // 标准模式：不按插件指定路径直接打开；必须让用户在系统面板中选择普通文档/文件夹。
                // 这样 App / 脚本 / 可执行文件 / 包无法绕过 .apps / .shell 权限与完全信任确认。
                let panel = NSOpenPanel()
                panel.canChooseFiles = true
                panel.canChooseDirectories = true
                panel.allowsMultipleSelection = false
                panel.canCreateDirectories = false
                panel.message = L10n.t("选择一个普通文档或文件夹供插件打开")
                NSApp.activate(ignoringOtherApps: true)
                guard panel.runModal() == .OK, let picked = panel.url else { trace?.cancelled = true; return false }
                guard PluginOpenPathPolicy.isAllowedStandardSelection(picked) else {
                    errorText = L10n.t("只能打开普通文档或文件夹；App、脚本和可执行文件需要对应权限并完全信任插件")
                    return false
                }
                guard NSWorkspace.shared.open(picked) else {
                    errorText = L10n.format("无法打开：%@", picked.path)
                    return false
                }
                onNotify(L10n.t("已打开文件"))
                return true
            }
            guard FileManager.default.fileExists(atPath: target.path) else {
                errorText = L10n.format("路径不存在：%@", target.path)
                return false
            }
            guard NSWorkspace.shared.open(target) else {
                errorText = L10n.format("无法打开：%@", target.path)
                return false
            }
            onNotify(L10n.t("已打开文件"))
            return true

        case .http:
            return await runHTTP(action, trace: trace)

        case .shell:
            return await confirmAndRunShell(action, trace: trace)

        case .readClipboard:
            outputFormat = .text
            output = NSPasteboard.general.string(forType: .string) ?? ""
            return true

        case .openApp:
            return await openApp(action)

        case .readFile:
            if isTrusted, let rawPath = action.path, !rendered(rawPath).isEmpty {
                return readFileDirect(rendered(rawPath))
            }
            // 标准模式不按插件给的路径直接读：让用户选择文件，避免读私钥/凭据
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK, let url = panel.url else { trace?.cancelled = true; return false }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            guard size <= 5 * 1024 * 1024 else {
                errorText = L10n.t("文件超过 5MB，已拒绝读取")
                return false
            }
            do {
                let limit = 5 * 1024 * 1024
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                let data = try handle.read(upToCount: limit + 1) ?? Data()
                guard data.count <= limit else {
                    errorText = L10n.t("文件超过 5MB，已拒绝读取")
                    return false
                }
                outputFormat = .text
                output = String(data: data, encoding: .utf8) ?? ""
                return true
            } catch {
                errorText = L10n.format("读取失败：%@", error.localizedDescription)
                return false
            }

        case .writeFile:
            return writeFile(action)

        case .chooseFile:
            return chooseFile(action, trace: trace)

        case .notify:
            return await sendNotification(action)

        case .speak:
            speak(action)
            return true

        case .transform:
            return transform(action)

        case .script:
            return await runScript(action)

        case .sequence:
            for step in action.steps ?? [] {
                let ok = await run(step, depth: depth + 1)
                if !ok { return false }
            }
            return true

        case .branch:
            let matched = evaluate(action.condition)
            for step in (matched ? (action.thenActions ?? []) : (action.elseActions ?? [])) {
                let ok = await run(step, depth: depth + 1)
                if !ok { return false }
            }
            return true

        case .saveFile:
            return saveFile(action, trace: trace)

        case .openSettings:
            return openSettings(action)

        case .runShortcut:
            return runShortcut(action)

        case .runScript:
            return await runScriptAction(action, trace: trace)
        }
    }

    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func hexString(from color: Color) -> String {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.black
        let red = Int(round(ns.redComponent * 255))
        let green = Int(round(ns.greenComponent * 255))
        let blue = Int(round(ns.blueComponent * 255))
        return String(format: "%02X%02X%02X", red, green, blue)
    }

    private func evaluate(_ condition: PluginCondition?) -> Bool {
        guard let condition else { return true }
        let value = condition.field == "__output__" ? output : (values[condition.field] ?? "")
        switch condition.op {
        case .equals: return value == (condition.value ?? "")
        case .notEquals: return value != (condition.value ?? "")
        case .contains: return value.contains(condition.value ?? "")
        case .empty: return value.isEmpty
        case .notEmpty: return !value.isEmpty
        }
    }

    private func runScript(_ action: PluginAction) async -> Bool {
        let rawInput = action.input ?? action.text ?? ""
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? output
            : rendered(rawInput)
        let ops = action.ops ?? []
        let result = await Task.detached(priority: .userInitiated) {
            PluginScript.apply(input, ops: ops)
        }.value
        guard let result else {
            errorText = L10n.t("脚本处理失败：请检查 ops")
            return false
        }
        outputFormat = .text
        output = result
        return true
    }

    private func saveFile(_ action: PluginAction, trace: DiagnosticTrace?) -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = rendered(action.filename ?? "toolbox-plugin.txt")
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { trace?.cancelled = true; return false }
        let text = rendered(action.text ?? "")
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
            outputFormat = .text
            output = L10n.format("已保存：%@", url.path)
            onNotify(L10n.t("已保存文件"))
            return true
        } catch {
            errorText = L10n.format("保存失败：%@", error.localizedDescription)
            return false
        }
    }

    private func openSettings(_ action: PluginAction) -> Bool {
        let pane = rendered(action.pane ?? "")
        if pane.localizedCaseInsensitiveContains("Privacy_Accessibility") {
            guard Permissions.openAccessibilitySettings() else {
                errorText = L10n.t("无法打开系统设置，请手动前往 系统设置 → 隐私与安全性 → 辅助功能")
                return false
            }
            onNotify(L10n.t("已打开系统设置"))
            return true
        }
        let string = pane.isEmpty ? "x-apple.systempreferences:" : "x-apple.systempreferences:\(pane)"
        guard let url = URL(string: string) else {
            errorText = L10n.t("系统设置地址无效")
            return false
        }
        guard NSWorkspace.shared.open(url) else {
            errorText = L10n.t("无法打开系统设置")
            return false
        }
        onNotify(L10n.t("已打开系统设置"))
        return true
    }

    private func runShortcut(_ action: PluginAction) -> Bool {
        let name = rendered(action.shortcut ?? "")
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "shortcuts://run-shortcut?name=\(encoded)") else {
            errorText = L10n.t("快捷指令名称无效")
            return false
        }
        guard NSWorkspace.shared.open(url) else {
            errorText = L10n.t("无法运行快捷指令")
            return false
        }
        onNotify(L10n.t("正在运行快捷指令"))
        return true
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    private func runScriptAction(_ action: PluginAction, trace: DiagnosticTrace?) async -> Bool {
        guard isTrusted else {
            errorText = L10n.t("run_script 需要完全信任该插件")
            return false
        }
        guard let script = action.script, !script.isEmpty else {
            errorText = L10n.t("run_script 缺少 script")
            return false
        }
        let interpreter = action.interpreter ?? "sh"
        guard PluginManifest.scriptInterpreters.contains(interpreter) else {
            errorText = L10n.format("不支持的脚本解释器：%@", interpreter)
            return false
        }
        let scriptURL = URL(fileURLWithPath: pluginDirectoryPath, isDirectory: true)
            .appendingPathComponent(script)
            .standardizedFileURL
        guard scriptURL.path.hasPrefix(pluginDirectoryPath + "/"),
              FileManager.default.fileExists(atPath: scriptURL.path) else {
            errorText = L10n.format("找不到脚本：%@", script)
            return false
        }

        let outputDirectory = URL(fileURLWithPath: pluginOutputPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        let args = (action.arguments ?? []).map { rendered($0) }
        var command = [
            "TOOLBOX_PLUGIN_DIR=\(shellQuote(pluginDirectoryPath))",
            "TOOLBOX_PLUGIN_OUTPUT=\(shellQuote(pluginOutputPath))",
            "TOOLBOX_APP_BUNDLE=\(shellQuote(HostPaths.appBundlePath))",
        ].joined(separator: " ")
        command += " /usr/bin/env \(interpreter) \(shellQuote(scriptURL.path))"
        for arg in args {
            command += " " + shellQuote(arg)
        }

        runningActionID = action.id
        outputFormat = .text
        let result = await PluginShellRunner.execute(command, workingDirectory: outputDirectory, timeout: 120)
        trace?.record(result)
        runningActionID = nil
        output = result.output + (result.truncated ? L10n.t("\n（输出已截断）") : "")
        if result.timedOut {
            errorText = L10n.t("脚本超过 120 秒，已终止")
            return false
        }
        if result.status != 0 {
            errorText = L10n.format("脚本退出码 %@", String(result.status))
            return false
        }
        return true
    }

    private func expandedPath(_ path: String) -> String {
        (path as NSString).expandingTildeInPath
    }

    /// C04-08：等待系统真正接受打开请求后再返回，sequence 不会在失败前显示成功。
    private func openApp(_ action: PluginAction) async -> Bool {
        let bundleId = rendered(action.bundleId ?? "")
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else {
            errorText = L10n.format("找不到应用：%@", bundleId)
            return false
        }
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        self.errorText = error.localizedDescription
                        continuation.resume(returning: false)
                    } else {
                        self.onNotify(L10n.t("已打开应用"))
                        continuation.resume(returning: true)
                    }
                }
            }
        }
    }

    private func writeFile(_ action: PluginAction) -> Bool {
        let rawPath = rendered(action.path ?? "")
        if isTrusted {
            let path = PluginStore.resolveTrustedPath(
                rawPath,
                pluginID: manifest.id,
                pluginDirectory: pluginDirectory
            )
            guard !path.isEmpty else {
                errorText = L10n.t("write_file 缺少 path")
                return false
            }
            return writeText(to: URL(fileURLWithPath: path).standardizedFileURL, action: action)
        }
        guard !rawPath.hasPrefix("/") else {
            errorText = L10n.t("write_file 只允许相对路径，写入插件自己的 output 目录")
            return false
        }
        let root: URL
        if let pluginDirectory {
            root = pluginDirectory.appendingPathComponent("output", isDirectory: true)
        } else {
            root = PluginStore.defaultDirectory
                .appendingPathComponent(manifest.id, isDirectory: true)
                .appendingPathComponent("output", isDirectory: true)
        }
        let rootResolved = root.resolvingSymlinksInPath().standardizedFileURL
        let url = root.appendingPathComponent(rawPath).standardizedFileURL.resolvingSymlinksInPath()
        let parentResolved = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard (url.path == rootResolved.path || url.path.hasPrefix(rootResolved.path + "/")),
              (parentResolved.path == rootResolved.path
               || parentResolved.path.hasPrefix(rootResolved.path + "/")) else {
            errorText = L10n.t("write_file 路径越界（含符号链接），只能写入插件 output 目录")
            return false
        }

        return writeText(to: url, action: action)
    }

    private func writeText(to url: URL, action: PluginAction) -> Bool {
        let text = rendered(action.text ?? "")
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if action.append == true, FileManager.default.fileExists(atPath: url.path) {
                // 追加只打开已存在文件；打开失败必须报错，绝不能回退成覆盖写。
                let handle = try FileHandle(forWritingTo: url)
                defer { try? handle.close() }
                _ = try handle.seekToEnd()
                try handle.write(contentsOf: Data(text.utf8))
            } else {
                try text.write(to: url, atomically: true, encoding: .utf8)
            }
            outputFormat = .text
            output = L10n.format("已写入：%@", url.path)
            onNotify(L10n.format("已写入 %@", url.lastPathComponent))
            return true
        } catch {
            errorText = L10n.format("写入失败：%@", error.localizedDescription)
            return false
        }
    }

    private func readFileDirect(_ rawPath: String) -> Bool {
        let path = PluginStore.resolveTrustedPath(
            rawPath,
            pluginID: manifest.id,
            pluginDirectory: pluginDirectory
        )
        do {
            let limit = 5 * 1024 * 1024
            let handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { try? handle.close() }
            let data = try handle.read(upToCount: limit + 1) ?? Data()
            guard data.count <= limit else {
                errorText = L10n.t("文件超过 5MB，已拒绝读取")
                return false
            }
            outputFormat = .text
            output = String(data: data, encoding: .utf8) ?? ""
            return true
        } catch {
            errorText = L10n.format("读取失败：%@", error.localizedDescription)
            return false
        }
    }

    private func chooseFile(_ action: PluginAction, trace: DiagnosticTrace?) -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        if let extensions = action.extensions, !extensions.isEmpty {
            panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { trace?.cancelled = true; return false }
        outputFormat = .text
        output = url.path
        // 只返回路径，不偷偷写通用剪贴板（未声明 .clipboard 权限不得获得剪贴板能力）。
        if manifest.permissions.contains(.clipboard) {
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(url.path, forType: .string)
        }
        onNotify(L10n.format("已选择：%@", url.lastPathComponent))
        return true
    }

    /// C04-08：等待通知已提交/权限结果后再返回，避免 sequence 提前显示成功。
    private func sendNotification(_ action: PluginAction) async -> Bool {
        let title = rendered(action.notifyTitle ?? pageTitle)
        let body = rendered(action.text ?? "")
        let minutes = max(action.delayMinutes ?? 0, 0)
        let center = UNUserNotificationCenter.current()
        return await withCheckedContinuation { continuation in
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                guard granted else {
                    DispatchQueue.main.async {
                        self.errorText = L10n.t("系统通知权限未开启")
                        continuation.resume(returning: false)
                    }
                    return
                }
                let content = UNMutableNotificationContent()
                content.title = title
                content.body = body
                content.sound = .default
                let trigger = minutes == 0
                    ? nil
                    : UNTimeIntervalNotificationTrigger(timeInterval: Double(minutes) * 60, repeats: false)
                let request = UNNotificationRequest(
                    identifier: "plugin." + UUID().uuidString,
                    content: content,
                    trigger: trigger
                )
                center.add(request) { error in
                    DispatchQueue.main.async {
                        if let error {
                            self.errorText = error.localizedDescription
                            continuation.resume(returning: false)
                        } else {
                            self.onNotify(minutes == 0 ? L10n.t("已发送通知") : L10n.format("已设置 %@ 分钟后提醒", String(minutes)))
                            continuation.resume(returning: true)
                        }
                    }
                }
            }
        }
    }

    private func speak(_ action: PluginAction) {
        let text = rendered(action.text ?? "")
        guard !text.isEmpty else { return }
        let utterance = AVSpeechUtterance(string: text)
        if let rate = action.rate {
            utterance.rate = Float(max(0.1, min(rate, 1.0)))
        }
        Self.speechSynthesizer.speak(utterance)
        onNotify(L10n.t("正在朗读"))
    }

    private func transform(_ action: PluginAction) -> Bool {
        let text = rendered(action.text ?? "")
        let mode = action.mode ?? ""
        var result: String?
        switch mode {
        case "base64_encode":
            result = Data(text.utf8).base64EncodedString()
        case "base64_decode":
            if let data = Data(base64Encoded: text) {
                result = String(data: data, encoding: .utf8)
            }
        case "url_encode":
            result = PluginScript.urlEncode(text)
        case "url_decode":
            result = text.removingPercentEncoding
        case "json_pretty":
            if let data = text.data(using: .utf8),
               let object = try? JSONSerialization.jsonObject(with: data),
               let pretty = try? JSONSerialization.data(
                   withJSONObject: object,
                   options: [.prettyPrinted, .sortedKeys]
               ) {
                result = String(data: pretty, encoding: .utf8)
            }
        case "uppercase":
            result = text.uppercased()
        case "lowercase":
            result = text.lowercased()
        case "trim":
            result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        default:
            break
        }
        if let result {
            outputFormat = .text
            output = result
            return true
        }
        errorText = L10n.format("转换失败：%@", mode)
        return false
    }

    private func runHTTP(_ action: PluginAction, trace: DiagnosticTrace?) async -> Bool {
        guard let rawURL = URL(string: rendered(action.url ?? "")),
              let scheme = rawURL.scheme?.lowercased(),
              ["http", "https"].contains(scheme) else {
            errorText = L10n.t("只允许 http(s) URL")
            return false
        }
        if !isTrusted {
            guard PluginNetworkPolicy.isSafeRemoteURL(rawURL) else {
                errorText = L10n.t("只允许访问公网 http(s) 地址（禁止本机/内网/重定向）")
                return false
            }
            let host = rawURL.host ?? ""
            let resolves = await Task.detached(priority: .userInitiated) {
                PluginNetworkPolicy.resolvesToPublicHosts(host)
            }.value
            guard resolves else {
                errorText = L10n.t("域名解析到非公网地址或无法解析，已拒绝请求")
                return false
            }
        }
        let method = (action.method ?? "GET").uppercased()
        var request = URLRequest(url: rawURL)
        request.httpMethod = method
        request.timeoutInterval = 30
        for (key, value) in action.headers ?? [:] {
            request.setValue(rendered(value), forHTTPHeaderField: key)
        }
        if let body = action.body, !body.isEmpty {
            request.httpBody = rendered(body).data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }

        runningActionID = action.id
        outputFormat = action.output ?? .text
        await withCheckedContinuation { continuation in
            let deadline = PluginHTTPDeadline()
            let delegate = PluginHTTPDelegate(limit: 5 * 1024 * 1024, allowsRedirects: isTrusted) { data, response, error, limitExceeded in
                DispatchQueue.main.async {
                    self.runningActionID = nil
                    self.activeHTTPTask = nil
                    trace?.http = (response as? HTTPURLResponse)?.statusCode
                    let error = deadline.resolve(error, limitExceeded: limitExceeded)
                    if let error { trace?.record(error) }
                    if limitExceeded {
                        self.errorText = L10n.t("响应超过 5MB，已取消")
                        continuation.resume()
                        return
                    }
                    if let error {
                        self.errorText = error.localizedDescription
                        continuation.resume()
                        return
                    }
                    guard let http = response as? HTTPURLResponse else {
                        self.errorText = L10n.t("请求失败")
                        continuation.resume()
                        return
                    }
                    let payload = data ?? Data()
                    var text = String(data: payload, encoding: .utf8) ?? ""
                    if action.output == .json || action.output == .markdown,
                       let object = try? JSONSerialization.jsonObject(with: payload),
                       let pretty = try? JSONSerialization.data(
                           withJSONObject: object,
                           options: [.prettyPrinted, .sortedKeys]
                       ) {
                        text = String(data: pretty, encoding: .utf8) ?? text
                    }
                    if http.statusCode >= 400 {
                        self.errorText = "HTTP \(http.statusCode)"
                    }
                    self.output = text
                    continuation.resume()
                }
            }
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            configuration.timeoutIntervalForResource = 60
            let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
            delegate.session = session
            let task = session.dataTask(with: request)
            self.activeHTTPTask = task
            task.resume()
            // 绝对期限兜底：慢速持续返回或半开连接不能永久占用动作状态。
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak task] in
                guard let task, task.state == .running, deadline.requestCancellation() else { return }
                task.cancel()
            }
        }
        return errorText == nil
    }

    private func confirmAndRunShell(_ action: PluginAction, trace: DiagnosticTrace?) async -> Bool {
        let command = rendered(action.command ?? "")
        if !isTrusted {
            let alert = NSAlert()
            alert.messageText = "运行 Shell 命令？"
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 160))
            scroll.hasVerticalScroller = true
            let textView = NSTextView(frame: scroll.bounds)
            textView.isEditable = false
            textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            textView.string = command
            scroll.documentView = textView
            alert.accessoryView = scroll
            alert.addButton(withTitle: "运行")
            alert.addButton(withTitle: "取消")
            guard alert.runModal() == .alertFirstButtonReturn else { trace?.cancelled = true; return false }
        }

        runningActionID = action.id
        outputFormat = .text
        let outputDirectory: URL
        if let pluginDirectory {
            outputDirectory = pluginDirectory.appendingPathComponent("output", isDirectory: true)
        } else {
            outputDirectory = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

        let result = await PluginShellRunner.execute(command, workingDirectory: outputDirectory)
        trace?.record(result)
        runningActionID = nil
        output = result.output + (result.truncated ? L10n.t("\n（输出已截断）") : "")
        if result.timedOut {
            errorText = L10n.t("命令超过 30 秒，已终止")
            return false
        }
        if result.status != 0 {
            errorText = L10n.format("命令退出码 %@", String(result.status))
            return false
        }
        return true
    }

    /// 边跑边读 + 30s 超时 + 1MB 输出上限；子进程放进独立进程组，超时整组终止。
    private func defaultSymbol(for kind: PluginAction.Kind) -> String {
        switch kind {
        case .openURL: return "safari"
        case .openPath: return "folder"
        case .copy: return "doc.on.doc"
        case .paste: return "doc.on.clipboard"
        case .showText: return "text.alignleft"
        case .http: return "network"
        case .shell: return "terminal"
        case .openApp: return "app"
        case .readClipboard: return "doc.on.clipboard"
        case .readFile: return "doc.text"
        case .writeFile: return "square.and.arrow.down"
        case .chooseFile: return "folder.badge.plus"
        case .notify: return "bell"
        case .speak: return "speaker.wave.2"
        case .transform: return "wand.and.stars"
        case .script: return "terminal.fill"
        case .sequence: return "list.number"
        case .branch: return "arrow.triangle.branch"
        case .saveFile: return "square.and.arrow.down"
        case .openSettings: return "gearshape"
        case .runShortcut: return "command"
        case .runScript: return "doc.text"
        }
    }
}

/// 仅由主队列上的期限回调和完成回调访问。发出取消请求不代表取消成功。
final class PluginHTTPDeadline {
    private var requested = false
    private var completed = false

    func requestCancellation() -> Bool {
        guard !requested, !completed else { return false }
        requested = true
        return true
    }

    func resolve(_ error: Error?, limitExceeded: Bool) -> Error? {
        completed = true
        guard requested, !limitExceeded, (error as? URLError)?.code == .cancelled else { return error }
        return URLError(.timedOut)
    }
}

private final class PluginHTTPDelegate: NSObject, URLSessionDataDelegate {
    private let limit: Int
    private let completion: (Data?, URLResponse?, Error?, Bool) -> Void
    private var data = Data()
    private var finished = false
    private var limitExceeded = false
    private let allowsRedirects: Bool
    var session: URLSession?

    init(
        limit: Int,
        allowsRedirects: Bool = false,
        completion: @escaping (Data?, URLResponse?, Error?, Bool) -> Void
    ) {
        self.limit = limit
        self.allowsRedirects = allowsRedirects
        self.completion = completion
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(allowsRedirects ? request : nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !limitExceeded else { return }
        self.data.append(data)
        if self.data.count > limit {
            limitExceeded = true
            self.data = Data(self.data.prefix(limit))
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard !finished else { return }
        finished = true
        completion(data, task.response, error, limitExceeded)
        // C25-04：完成/取消后 finish 并失效 session，打断 session ↔ delegate 的强引用环。
        self.session?.finishTasksAndInvalidate()
        self.session = nil
    }
}
