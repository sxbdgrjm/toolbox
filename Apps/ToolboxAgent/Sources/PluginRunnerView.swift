import AppKit
import SwiftUI

/// 通用插件运行器：按 manifest 渲染输入字段与动作，不执行插件的任意代码。
struct PluginRunnerView: View {
    let manifest: PluginManifest
    let theme: ThemeTokens
    let actions: PanelActions
    var onNotify: (String) -> Void = { _ in }

    @State private var values: [String: String] = [:]
    @State private var output = ""
    @State private var outputFormat: PluginAction.Output = .text
    @State private var runningActionID: String?
    @State private var errorText: String?

    private var tint: Color { Color(hexValue: manifest.displayTintHex) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let description = manifest.description, !description.isEmpty {
                    Text(description)
                        .font(.system(size: 10.5, design: theme.fontDesign))
                        .foregroundStyle(theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !manifest.fields.isEmpty {
                    fieldsCard
                }

                actionsCard

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 10, design: theme.fontDesign))
                        .foregroundStyle(Color(hex: 0xD7263D))
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !output.isEmpty {
                    outputCard
                }
            }
            .padding(12)
        }
        .scrollIndicators(.never)
        .onAppear(perform: loadDefaults)
    }

    // MARK: 表单

    private var fieldsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(manifest.fields) { field in
                VStack(alignment: .leading, spacing: 3) {
                    Text(field.label)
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
            ForEach(manifest.actions) { action in
                Button {
                    run(action)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: action.systemImage ?? defaultSymbol(for: action.kind))
                            .font(.system(size: 10, weight: .semibold))
                        Text(action.title)
                            .font(.system(size: 11.5, weight: .semibold, design: theme.fontDesign))
                        Spacer(minLength: 0)
                        if runningActionID == action.id {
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
                .disabled(runningActionID != nil)
            }

            if !manifest.permissions.isEmpty {
                Text("权限：\(manifest.permissionSummary)")
                    .font(.system(size: 9, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
            }
        }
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
                    onNotify("已复制输出")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.secondaryText)
                }
                .buttonStyle(.plain)
                .help("复制输出")
            }

            if outputFormat == .markdown {
                MarkdownView(text: output, theme: theme, fontSize: 11)
            } else {
                Text(output)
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
        var next = values
        for field in manifest.fields where next[field.id] == nil {
            next[field.id] = field.defaultValue ?? ""
        }
        values = next
    }

    private func rendered(_ template: String) -> String {
        PluginTemplate.render(
            template,
            values: values,
            clipboard: NSPasteboard.general.string(forType: .string)
        )
    }

    private func run(_ action: PluginAction) {
        errorText = nil
        if let permission = action.requiredPermission,
           !manifest.permissions.contains(permission) {
            errorText = "插件未声明「\(permission.displayName)」权限，动作已拒绝执行。"
            return
        }

        switch action.kind {
        case .showText:
            outputFormat = .text
            output = rendered(action.text ?? "")

        case .copy:
            let text = rendered(action.text ?? "")
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(text, forType: .string)
            onNotify("已复制")

        case .paste:
            actions.paste(rendered(action.text ?? ""))

        case .openURL:
            guard let url = URL(string: rendered(action.url ?? "")) else {
                errorText = "URL 无效"
                return
            }
            if NSWorkspace.shared.open(url) {
                onNotify("已打开链接")
            } else {
                errorText = "无法打开链接"
            }

        case .openPath:
            let path = (rendered(action.path ?? "") as NSString).expandingTildeInPath
            if NSWorkspace.shared.open(URL(fileURLWithPath: path)) {
                onNotify("已打开文件")
            } else {
                errorText = "无法打开：\(path)"
            }

        case .http:
            runHTTP(action)

        case .shell:
            confirmAndRunShell(action)
        }
    }

    private func runHTTP(_ action: PluginAction) {
        guard let rawURL = URL(string: rendered(action.url ?? "")) else {
            errorText = "URL 无效"
            return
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
        Task { @MainActor in
            defer { runningActionID = nil }
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    errorText = "请求失败"
                    return
                }
                var text = String(data: data, encoding: .utf8) ?? ""
                if action.output == .json || action.output == .markdown {
                    if let object = try? JSONSerialization.jsonObject(with: data),
                       let pretty = try? JSONSerialization.data(
                           withJSONObject: object,
                           options: [.prettyPrinted, .sortedKeys]
                       ) {
                        text = String(data: pretty, encoding: .utf8) ?? text
                    }
                }
                if http.statusCode >= 400 {
                    errorText = "HTTP \(http.statusCode)"
                }
                output = text
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func confirmAndRunShell(_ action: PluginAction) {
        let command = rendered(action.command ?? "")
        let alert = NSAlert()
        alert.messageText = "运行 Shell 命令？"
        alert.informativeText = command
        alert.addButton(withTitle: "运行")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        runningActionID = action.id
        outputFormat = .text
        Task { @MainActor in
            defer { runningActionID = nil }
            let result = await Task.detached(priority: .userInitiated) { () -> (Int32, String) in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", command]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
                } catch {
                    return (-1, error.localizedDescription)
                }
            }.value

            output = result.1
            if result.0 != 0 {
                errorText = "命令退出码 \(result.0)"
            }
        }
    }

    private func defaultSymbol(for kind: PluginAction.Kind) -> String {
        switch kind {
        case .openURL: return "safari"
        case .openPath: return "folder"
        case .copy: return "doc.on.doc"
        case .paste: return "doc.on.clipboard"
        case .showText: return "text.alignleft"
        case .http: return "network"
        case .shell: return "terminal"
        }
    }
}
