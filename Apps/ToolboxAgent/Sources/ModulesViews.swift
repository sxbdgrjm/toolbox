import AppKit
import SwiftUI

// MARK: - 计算器（含软键盘按钮）

struct CalculatorView: View {
    let theme: ThemeTokens
    var onBecomeKey: () -> Void = {}

    @State private var expression = ""
    @State private var result = ""
    @ObservedObject var history: CalculationHistory
    @State var mode: Mode = .normal
    enum Mode: String, CaseIterable {
        case normal = "标准", science = "科学", units = "换算", recent = "历史"
    }
    @State private var evaluationToken = 0
    @FocusState private var focused: Bool

    private var keys: [[String]] {
        mode == .science ? [
            ["sin(", "cos(", "tan(", "π", "⌫"],
            ["sqrt(", "ln(", "log(", "^", "C"],
            ["7", "8", "9", "(", ")"],
            ["4", "5", "6", "×", "÷"],
            ["1", "2", "3", "+", "−"],
            ["0", ".", "%", "e", "="]
        ] : [
            ["C", "⌫", "(", ")"],
            ["7", "8", "9", "÷"],
            ["4", "5", "6", "×"],
            ["1", "2", "3", "−"],
            ["0", ".", "%", "+"],
            ["="]
        ]
    }

    private let operators: Set<String> = ["÷", "×", "−", "+", "%"]

    var body: some View {
        VStack(spacing: 8) {
            ToolSegments(options: Mode.allCases, selection: $mode, theme: theme) { $0.rawValue }
            if mode == .units {
                UnitConverterView(theme: theme)
            } else if mode == .recent {
                historyList
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        display
                        ForEach(keys, id: \.self) { row in
                            HStack(spacing: 6) {
                                ForEach(row, id: \.self) { key in
                                    CalcKey(label: key, theme: theme,
                                            kind: key == "=" ? .equals : operators.contains(key) ? .operator : .digit,
                                            action: { tap(key) })
                                }
                            }
                        }
                        if mode == .science {
                            Text("三角函数使用弧度 · log 为常用对数")
                                .font(.caption).foregroundStyle(theme.secondaryText)
                        }
                    }.padding(.bottom, 6)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding(.horizontal, 14).padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
        .onAppear {
            onBecomeKey()
            DispatchQueue.main.async { focused = true }
        }
    }

    private var historyList: some View {
        VStack {
            HStack {
                Text("本次运行 · 最多 50 条").font(.caption).foregroundStyle(theme.secondaryText)
                Spacer()
                Button("清空") { history.entries.removeAll() }.disabled(history.entries.isEmpty)
            }
            if history.entries.isEmpty {
                Spacer()
                Label("暂无计算记录", systemImage: "clock.arrow.circlepath")
                    .font(.callout).foregroundStyle(theme.secondaryText)
                Spacer()
            } else {
                entries
            }
        }
    }

    private var entries: some View {
        ScrollView {
            LazyVStack {
                ForEach(history.entries.reversed()) { entry in
                    Button {
                        expression = entry.expression
                        result = entry.result
                        mode = .normal
                        focused = true
                    } label: {
                        HStack {
                            Text(verbatim: entry.expression).lineLimit(1).foregroundStyle(theme.secondaryText)
                            Spacer()
                            Text(verbatim: entry.result).foregroundStyle(theme.primaryText)
                        }
                        .font(.body.monospaced()).padding(10).cardSurface(theme, radius: 9)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    private var display: some View {
        VStack(alignment: .trailing, spacing: 2) {
            TextField("输入算式", text: $expression)
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .regular, design: .monospaced))
                .foregroundStyle(theme.primaryText)
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onSubmit(evaluate)

            Text(result.isEmpty ? "0" : result)
                .font(.system(size: 24, weight: .semibold, design: .monospaced))
                .foregroundStyle(result.isEmpty ? theme.tertiaryText.opacity(0.7) : theme.primaryText)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .textSelection(.enabled)
                .onTapGesture {
                    guard !result.isEmpty else { return }
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(result, forType: .string)
                }
                .help("点击复制结果")

            if mode == .normal && !history.entries.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(history.entries.suffix(5)) { entry in
                            Button(entry.text) {
                                expression = entry.expression
                                focused = true
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 9.5, design: .monospaced))
                            .foregroundStyle(theme.tertiaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(theme.chipBackground))
                        }
                    }
                }
                .frame(height: 18)
            }

        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .trailing)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(theme.fieldFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(focused ? theme.accent.opacity(0.45) : theme.cardBorder, lineWidth: focused ? 1 : 0.5)
        )
        .animation(.easeOut(duration: 0.15), value: focused)
    }

    private func tap(_ key: String) {
        switch key {
        case "C":
            expression = ""
            result = ""
            evaluationToken &+= 1
        case "⌫":
            if !expression.isEmpty { expression.removeLast() }
        case "=":
            evaluate()
        case "×": expression.append("×")
        case "÷": expression.append("÷")
        case "−": expression.append("−")
        default:
            expression.append(key)
        }
    }

    private func evaluate() {
        let snapshot = expression
        evaluationToken &+= 1
        let token = evaluationToken
        // 求值放到后台：超长输入 / 深括号不会卡住主线程，也不会在 UI 线程上栈溢出。
        Task { @MainActor in
            let outcome = await Calc.evaluateAsync(snapshot)
            guard token == evaluationToken, snapshot == self.expression else { return }
            apply(outcome, expression: snapshot)
        }
    }

    private func apply(_ outcome: Calc.Result, expression: String) {
        switch outcome {
        case .value(let value):
            result = Calc.format(value)
            history.append(CalcHistoryEntry(expression: expression, result: result))
        case .error(let message):
            result = message
        }
    }
}

/// 由面板持有。离开计算器后保留历史，退出 Agent 后清空。
final class CalculationHistory: ObservableObject {
    @Published var entries: [CalcHistoryEntry] = []
    func append(_ entry: CalcHistoryEntry) {
        entries.append(entry)
        if entries.count > 50 { entries.removeFirst() }
    }
}

struct CalcHistoryEntry: Identifiable, Equatable {
    let id = UUID()
    let expression: String
    let result: String
    var text: String { "\(expression) = \(result)" }
}

private struct CalcKey: View {
    enum Kind {
        case digit
        case `operator`
        case equals
    }

    let label: String
    let theme: ThemeTokens
    let kind: Kind
    let action: () -> Void

    @State private var hovering = false

    private var foreground: Color {
        switch kind {
        case .equals: return .white
        case .operator: return theme.accent
        case .digit: return theme.primaryText
        }
    }

    private var background: AnyShapeStyle {
        switch kind {
        case .equals:
            return theme.accentFill
        case .operator:
            return AnyShapeStyle(theme.accent.opacity(hovering ? 0.24 : 0.14))
        case .digit:
            if hovering {
                return AnyShapeStyle(theme.accent.opacity(0.14))
            }
            return theme.fieldFill
        }
    }

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: kind == .equals ? 15 : 13.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity, minHeight: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(background)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            kind == .equals ? Color.clear : theme.cardBorder,
                            lineWidth: 0.5
                        )
                )
                .shadow(
                    color: kind == .equals ? theme.accentShadow : Color.clear,
                    radius: kind == .equals ? 5 : 0,
                    x: 0,
                    y: kind == .equals ? 2 : 0
                )
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
    }
}

enum Calc {
    enum Result {
        case value(Double)
        case error(String)
    }

    private enum CalcError: Error {
        case invalid
        case divideByZero
        case tooDeep
    }

    /// 输入长度上限：超长算式直接拒绝，避免无意义的递归与 CPU 消耗。
    static let maxInputLength = 4096
    /// 括号 / 一元运算嵌套上限：避免递归下降耗尽调用栈。
    static let maxNestingDepth = 64

    /// 后台求值入口（UI 调用）；同步 `evaluate` 保留给测试与轻量复用。
    static func evaluateAsync(_ input: String) async -> Result {
        await Task.detached(priority: .userInitiated) {
            evaluate(input)
        }.value
    }

    static func evaluate(_ input: String) -> Result {
        guard input.count <= maxInputLength else {
            return .error(L10n.format("算式过长（最多 %@ 个字符）", String(maxInputLength)))
        }

        let source = input
            .replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")

        var index = source.startIndex

        func skipWhitespace() {
            while index < source.endIndex, source[index].isWhitespace {
                index = source.index(after: index)
            }
        }

        func peek() -> Character? {
            skipWhitespace()
            return index < source.endIndex ? source[index] : nil
        }

        func advance() {
            index = source.index(after: index)
        }

        func number() -> Double? {
            skipWhitespace()
            guard index < source.endIndex else { return nil }
            var hasDigit = false
            var string = ""
            while index < source.endIndex, source[index].isNumber || source[index] == "." {
                string.append(source[index])
                if source[index].isNumber { hasDigit = true }
                index = source.index(after: index)
            }
            guard hasDigit, let value = Double(string) else { return nil }
            return value
        }

        // 百分比采用后缀语义：50% = 0.5；200 + 10% = 220（相对当前值），200 × 10% = 20。
        var nestingDepth = 0

        func primary() throws -> (value: Double, isPercent: Bool) {
            nestingDepth += 1
            defer { nestingDepth -= 1 }
            guard nestingDepth <= maxNestingDepth else { throw CalcError.tooDeep }
            skipWhitespace()
            guard let char = peek() else { throw CalcError.invalid }
            if char == "-" || char == "+" {
                advance()
                let rhs = try primary()
                return (char == "-" ? -rhs.value : rhs.value, rhs.isPercent)
            }
            var value: Double
            if char == "π" || char == "e" {
                value = char == "π" ? .pi : exp(1)
                advance()
            } else if char == "(" || char.isLetter {
                var name = ""
                while index < source.endIndex, source[index].isLetter {
                    name.append(source[index]); advance()
                }
                guard peek() == "(" else { throw CalcError.invalid }
                advance()
                let argument = try expression()
                guard peek() == ")" else { throw CalcError.invalid }
                advance()
                switch name {
                case "": value = argument
                case "sin": value = sin(argument)
                case "cos": value = cos(argument)
                case "tan" where abs(cos(argument)) > 1e-14: value = tan(argument)
                case "sqrt" where argument >= 0: value = sqrt(argument)
                case "log" where argument > 0: value = log10(argument)
                case "ln" where argument > 0: value = log(argument)
                default: throw CalcError.invalid
                }
            } else {
                guard let parsed = number() else { throw CalcError.invalid }
                value = parsed
            }
            if peek() == "^" {
                advance()
                let exponent = try primary()
                value = pow(value, exponent.value)
            }
            guard value.isFinite else { throw CalcError.invalid }
            var isPercent = false
            skipWhitespace()
            if peek() == "%" {
                advance()
                value /= 100
                isPercent = true
            }
            return (value, isPercent)
        }

        func term() throws -> (value: Double, isPercent: Bool) {
            var current = try primary()
            while true {
                guard let op = peek() else { break }
                if op == "*" {
                    advance()
                    let rhs = try primary()
                    current = (current.value * rhs.value, false)
                } else if op == "/" {
                    advance()
                    let rhs = try primary()
                    guard rhs.value != 0 else { throw CalcError.divideByZero }
                    current = (current.value / rhs.value, false)
                } else {
                    break
                }
            }
            return current
        }

        func expression() throws -> Double {
            var value = try term().value
            while true {
                guard let op = peek() else { break }
                if op == "+" || op == "-" {
                    advance()
                    let rhs = try term()
                    if rhs.isPercent {
                        let delta = value * rhs.value
                        value += (op == "+" ? delta : -delta)
                    } else {
                        value += (op == "+" ? rhs.value : -rhs.value)
                    }
                } else {
                    break
                }
            }
            return value
        }

        do {
            let value = try expression()
            skipWhitespace()
            if index != source.endIndex { return .error("无法解析") }
            if value.isNaN { return .error("错误（如 0÷0）") }
            if value.isInfinite { return .error("溢出 / 除 0") }
            return .value(value)
        } catch CalcError.divideByZero {
            return .error("除数不能为 0")
        } catch CalcError.tooDeep {
            return .error(L10n.format("括号嵌套过深（最多 %@ 层）", String(maxNestingDepth)))
        } catch {
            return .error("无法解析")
        }
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        return String(format: "%.12g", value)
    }
}

// MARK: - 快速启动（可增删 + 文件选择）

/// 启动项目标解析 / 打开的唯一实现：LauncherView 与 SearchView 共用。
/// - 先展开 `~`，`~/Documents` 与绝对路径走同一套打开逻辑；
/// - 文件/目录存在 → 按路径打开；否则带 scheme 的 URL → 直接打开；否则补 `https://`；
/// - 只在系统接受打开请求时返回 `.opened`，调用方据此更新最近使用 / 提示，失败不会误标最近使用。
enum LauncherTarget {
    enum OpenResult {
        case opened
        case empty
        case unrecognized
        case rejected

        var failureMessage: String? {
            switch self {
            case .opened: return nil
            case .empty: return "请输入地址或路径"
            case .unrecognized: return "无法识别该地址"
            case .rejected: return "打开失败：地址或文件不可用"
            }
        }
    }

    static func resolve(_ raw: String) -> URL? {
        let expanded = (raw as NSString).expandingTildeInPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expanded.isEmpty else { return nil }
        if FileManager.default.fileExists(atPath: expanded) {
            return URL(fileURLWithPath: expanded)
        }
        if let candidate = URL(string: expanded), candidate.scheme != nil {
            return candidate
        }
        return URL(string: "https://" + expanded)
    }

    @discardableResult
    static func open(_ raw: String) -> OpenResult {
        let expanded = (raw as NSString).expandingTildeInPath
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expanded.isEmpty else { return .empty }
        guard let url = resolve(raw) else { return .unrecognized }
        return NSWorkspace.shared.open(url) ? .opened : .rejected
    }
}

struct LauncherView: View {
    @ObservedObject var store: LauncherStore
    let theme: ThemeTokens
    var onCollapse: () -> Void = {}
    var onHideForPicker: () -> Void = {}
    var onShow: () -> Void = {}

    @State private var input = ""
    @State private var groupInput = ""
    @State private var message = ""
    @State private var editingID: UUID?
    @State private var editorName = ""
    @State private var editorTarget = ""
    @State private var editorGroup = ""
    @FocusState private var fieldFocused: Bool

    private let launcherTint = Color(hex: 0x2BB3D6)

    /// 优先显示本次操作反馈；没有反馈时显示 Store 的数据加载告警（损坏已备份 / 版本过高）。
    private var displayedMessage: String {
        if !message.isEmpty { return message }
        return store.loadWarning ?? ""
    }

    var body: some View {
        VStack(spacing: 0) {
            inputRow
                .padding(.horizontal, 12)
                .padding(.top, 10)

            if editingID != nil {
                editorCard
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
            }

            HStack(spacing: 6) {
                SectionHeader(title: "快捷方式", theme: theme, systemImage: "square.grid.2x2")
                Spacer(minLength: 0)
                Text("\(store.entries.count)")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(theme.tertiaryText)
            }
            .padding(.horizontal, 16)
            .padding(.top, 11)
            .padding(.bottom, 6)

            entryList

            if !displayedMessage.isEmpty {
                Text(displayedMessage)
                    .font(.system(size: 9.5, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
    }

    private var inputRow: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.tertiaryText)

                TextField("网址、文件或文件夹", text: $input)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .focused($fieldFocused)
                    .onSubmit { open(input) }
            }
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.fieldFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(fieldFocused ? theme.accent.opacity(0.5) : theme.cardBorder, lineWidth: fieldFocused ? 1 : 0.5)
            )
            .animation(.easeOut(duration: 0.15), value: fieldFocused)

            // 可选分组：留空表示未分组。
            HStack(spacing: 4) {
                Image(systemName: "folder")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(theme.tertiaryText)
                TextField("分组", text: $groupInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 10.5, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .frame(width: 48)
            }
            .padding(.horizontal, 7)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(theme.fieldFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: 0.5)
            )
            .help("可选：给新快捷方式分组，留空为「未分组」")

            IconActionButton(symbol: "plus", theme: theme, size: 28, help: "添加到快捷方式") { addEntry() }
            IconActionButton(symbol: "folder", theme: theme, size: 28, help: "选择文件或文件夹") { pickFile() }
            PillButton(title: "打开", theme: theme, prominent: true, help: "打开输入的内容") { open(input) }
        }
    }

    /// 编辑已有启动项：名称 / 目标路径 / 分组。
    private var editorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                TextField("名称", text: $editorName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium, design: theme.fontDesign))
                    .foregroundStyle(theme.primaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(theme.fieldFill)
                    )

                HStack(spacing: 4) {
                    Image(systemName: "folder")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(theme.tertiaryText)
                    TextField("分组（可选）", text: $editorGroup)
                        .textFieldStyle(.plain)
                        .font(.system(size: 10.5, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                        .frame(width: 80)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.fieldFill)
                )
            }

            TextField("网址、文件或文件夹路径", text: $editorTarget)
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(theme.primaryText)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(theme.fieldFill)
                )

            HStack(spacing: 6) {
                Text("编辑快捷方式")
                    .font(.system(size: 10, design: theme.fontDesign))
                    .foregroundStyle(theme.tertiaryText)

                if !store.existingGroups.isEmpty {
                    Menu {
                        ForEach(store.existingGroups, id: \.self) { group in
                            Button(group) { editorGroup = group }
                        }
                        if !editorGroup.isEmpty {
                            Divider()
                            Button("清空分组") { editorGroup = "" }
                        }
                    } label: {
                        Image(systemName: "folder.badge.plus")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(theme.secondaryText)
                            .frame(width: 21, height: 21)
                            .background(Circle().fill(theme.chipBackground))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("选择已有分组")
                }

                Spacer(minLength: 0)

                PillButton(title: "取消", theme: theme) { resetEditor() }
                PillButton(
                    title: "保存",
                    theme: theme,
                    systemImage: "tray.and.arrow.down",
                    prominent: true,
                    enabled: !editorTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ) {
                    saveEdit()
                }
            }
        }
        .padding(10)
        .cardSurface(theme, interactive: false)
    }

    private var entryList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                if store.entries.isEmpty {
                    emptyState
                } else {
                    ForEach(store.groupedEntries, id: \.title) { section in
                        groupHeader(section.title, count: section.entries.count)

                        ForEach(section.entries) { entry in
                            LauncherRowView(
                                entry: entry,
                                theme: theme,
                                tint: launcherTint,
                                onOpen: {
                                    open(entry.target, entryID: entry.id)
                                },
                                onEdit: {
                                    startEdit(entry)
                                },
                                onDelete: {
                                    store.delete(id: entry.id)
                                    if editingID == entry.id { resetEditor() }
                                    message = "已删除"
                                }
                            )
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .scrollIndicators(.never)
    }

    private func groupHeader(_ title: String, count: Int) -> some View {
        HStack(spacing: 6) {
            Image(systemName: title == LauncherEntry.ungroupedTitle ? "tray" : "folder.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.tertiaryText)
            Text(verbatim: title == LauncherEntry.ungroupedTitle ? L10n.t(title) : title)
                .font(.system(size: 10.5, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .lineLimit(1)
            Text("\(count)")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(theme.tertiaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        VStack(spacing: 7) {
            IconTile(symbol: "square.grid.2x2", tint: launcherTint, theme: theme, size: 40)
                .padding(.bottom, 2)
            Text("还没有快捷方式")
                .font(.system(size: 12, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
            Text("粘一个网址，或点文件夹按钮挑一个 App / 目录。")
                .font(.system(size: 10, design: theme.fontDesign))
                .foregroundStyle(theme.tertiaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 230)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
    }

    private func addEntry() {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            message = "请输入地址或路径"
            return
        }
        store.add(name: derivedName(for: trimmed), target: trimmed, group: groupInput)
        input = ""
        message = "已添加"
    }

    // MARK: 编辑

    private func startEdit(_ entry: LauncherEntry) {
        editingID = entry.id
        editorName = entry.name
        editorTarget = entry.target
        editorGroup = entry.group ?? ""
        fieldFocused = false
    }

    private func saveEdit() {
        guard let editingID else { return }
        let target = editorTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else {
            message = "请填写地址或路径"
            return
        }
        store.update(id: editingID, name: editorName, target: target, group: editorGroup)
        resetEditor()
        message = "已更新"
    }

    private func resetEditor() {
        editingID = nil
        editorName = ""
        editorTarget = ""
        editorGroup = ""
    }

    private func derivedName(for target: String) -> String {
        let expanded = (target as NSString).expandingTildeInPath
        if FileManager.default.fileExists(atPath: expanded) {
            return URL(fileURLWithPath: expanded).lastPathComponent
        }
        if let url = URL(string: target), let host = url.host {
            return host
        }
        if let url = URL(string: "https://" + target), let host = url.host {
            return host
        }
        return target
    }

    private func pickFile() {
        onHideForPicker()
        DispatchQueue.main.async {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "添加"
            NSApp.activate(ignoringOtherApps: true)
            if panel.runModal() == .OK, let url = panel.url {
                store.add(name: url.lastPathComponent, target: url.path, group: groupInput)
                message = "已添加"
            }
            onShow()
        }
    }

    private func open(_ raw: String, entryID: UUID? = nil) {
        let outcome = LauncherTarget.open(raw)
        switch outcome {
        case .opened:
            // 只有系统接受打开请求后才更新“最近使用”。
            if let entryID { store.touch(id: entryID) }
            message = "已打开"
            onCollapse()
        case .empty, .unrecognized, .rejected:
            message = outcome.failureMessage ?? "无法识别该地址"
        }
    }
}

// MARK: - 快捷方式行

private struct LauncherRowView: View {
    let entry: LauncherEntry
    let theme: ThemeTokens
    let tint: Color
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    private var expandedTarget: String { (entry.target as NSString).expandingTildeInPath }

    private var isFile: Bool {
        expandedTarget.hasPrefix("/") || FileManager.default.fileExists(atPath: expandedTarget)
    }

    var body: some View {
        HStack(spacing: 9) {
            IconTile(symbol: isFile ? "folder.fill" : "globe", tint: tint, theme: theme, size: 28)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(verbatim: entry.name)
                        .font(.system(size: 12, weight: .medium, design: theme.fontDesign))
                        .foregroundStyle(theme.primaryText)
                        .lineLimit(1)

                    if let group = LauncherEntry.normalizedGroup(entry.group) {
                        TagChip(text: group, theme: theme, tint: tint, verbatim: true)
                    }
                }
                Text(verbatim: entry.target)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(theme.tertiaryText)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 2) {
                IconActionButton(symbol: "pencil", theme: theme, size: 22, help: "编辑", action: onEdit)
                IconActionButton(symbol: "trash", theme: theme, size: 22, help: "删除", action: onDelete)
            }
            .opacity(hovering ? 1 : 0)
            .allowsHitTesting(hovering)
            .animation(.easeOut(duration: 0.14), value: hovering)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .cardSurface(theme, radius: 12)
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.pointingHand.set()
            }
        }
        .onTapGesture { onOpen() }
        .help(entry.target)
    }
}
