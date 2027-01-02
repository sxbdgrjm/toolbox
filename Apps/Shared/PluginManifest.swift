import Foundation

// MARK: - 插件协议（schemaVersion = 1）
//
// 一个插件就是一个 zip 包（根目录 plugin.json + 任意资源），结构见 docs/PLUGIN-SPEC.md。
// 宿主解释声明式字段/布局/动作；只有 run_script / postInstall 在完全信任下才执行脚本。

enum PluginPermission: String, Codable, CaseIterable, Hashable {
    case network
    case clipboard
    case files
    case shell
    case apps
    case notifications
    case speech
    case shortcuts
    case native

    var displayName: String {
        switch self {
        case .network: return "网络"
        case .clipboard: return "剪贴板"
        case .files: return "文件"
        case .shell: return "Shell"
        case .apps: return "应用"
        case .notifications: return "通知"
        case .speech: return "朗读"
        case .shortcuts: return "快捷指令"
        case .native: return "原生代码"
        }
    }
}

struct PluginField: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case text
        case textarea
        case number
        case secret
        case select
        case toggle
        case date
        case slider
        case color
    }

    let id: String
    let label: String
    var placeholder: String?
    var kind: Kind?
    var defaultValue: String?
    var options: [String]?

    var resolvedKind: Kind { kind ?? .text }
}

struct PluginCondition: Codable, Hashable {
    enum Op: String, Codable {
        case equals
        case notEquals = "not_equals"
        case contains
        case empty
        case notEmpty = "not_empty"
    }

    let field: String
    let op: Op
    var value: String?
}

struct PluginAction: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case openURL = "open_url"
        case openPath = "open_path"
        case openApp = "open_app"
        case copy
        case paste
        case readClipboard = "read_clipboard"
        case showText = "show_text"
        case http
        case shell
        case readFile = "read_file"
        case writeFile = "write_file"
        case chooseFile = "choose_file"
        case saveFile = "save_file"
        case notify
        case speak
        case transform
        case script
        case sequence
        case branch
        case openSettings = "open_settings"
        case runShortcut = "run_shortcut"
        case runScript = "run_script"
    }

    enum Output: String, Codable {
        case text
        case markdown
        case json
    }

    let id: String
    let title: String
    let kind: Kind
    var systemImage: String?

    var url: String?
    var path: String?
    var text: String?
    var command: String?
    var bundleId: String?
    var notifyTitle: String?
    var mode: String?
    var append: Bool?
    var delayMinutes: Int?
    var rate: Double?
    var extensions: [String]?
    var filename: String?
    var pane: String?
    var shortcut: String?
    var script: String?
    var interpreter: String?
    var arguments: [String]?

    var method: String?
    var headers: [String: String]?
    var body: String?
    var output: Output?

    var input: String?
    var ops: [PluginOp]?
    var steps: [PluginAction]?
    var condition: PluginCondition?
    var thenActions: [PluginAction]?
    var elseActions: [PluginAction]?

    var requiredPermission: PluginPermission? {
        switch kind {
        case .http: return .network
        case .shell: return .shell
        case .copy, .paste, .readClipboard: return .clipboard
        case .openPath, .readFile, .writeFile, .chooseFile, .saveFile: return .files
        case .openApp: return .apps
        case .notify: return .notifications
        case .speak: return .speech
        case .openURL, .showText, .transform, .script, .sequence, .branch,
             .openSettings:
            return nil
        case .runShortcut: return .shortcuts
        case .runScript: return .shell
        }
    }
}

struct PluginLayout: Codable, Hashable {
    enum Kind: String, Codable {
        case vstack
        case hstack
        case grid
        case field
        case button
        case text
        case divider
        case spacer
        case output
        case image
    }

    let type: Kind
    var spacing: Double?
    var padding: Double?
    var columns: Int?
    var children: [PluginLayout]?
    var field: String?
    var action: String?
    var text: String?
    var systemImage: String?
    var style: String?
}

/// 插件自带的一个额外首页模块/页面：可以有自己的字段、动作和布局。
struct PluginModule: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    var subtitle: String?
    var icon: String?
    var tint: String?
    var fields: [PluginField]
    var actions: [PluginAction]
    var layout: PluginLayout?
}

/// 原生 Swift 插件模块元数据；宿主先展示卡片，点击时再加载 dylib。
struct NativeModuleSpec: Codable, Identifiable, Hashable {
    let id: String
    let title: String
    var subtitle: String?
    var icon: String?
    var tint: String?
}

/// 原生插件描述。dylib 是包内相对路径，entryClass 是 @objc 类名。
struct NativePluginSpec: Codable, Hashable {
    let dylib: String
    let entryClass: String
    var apiVersion: Int
    var modules: [NativeModuleSpec]
}

struct PluginManifest: Codable, Identifiable, Hashable {
    static let currentSchemaVersion = 1

    let schemaVersion: Int
    let id: String
    let name: String
    let version: String
    var author: String?
    var description: String?
    var icon: String?
    var tint: String?
    var permissions: [PluginPermission]
    var fields: [PluginField]
    var actions: [PluginAction]
    var layout: PluginLayout?
    /// zip 插件包里的安装脚本（相对路径）；仅在用户开启完全信任后执行，可用于修改宿主/复制资源。
    var postInstall: String?
    /// 额外首页模块/页面；插件可以借此向工具箱首页增加内容。
    var modules: [PluginModule]?
    /// 原生 Swift 插件：加载包内 dylib 并渲染真正的 AppKit / SwiftUI 页面。
    var native: NativePluginSpec?
    /// postInstall 修改了 Toolbox.app 时设为 true，主 App 会在脚本成功后自动重新签名。
    var resignHost: Bool?

    var displayIcon: String {
        guard let icon, !icon.isEmpty else { return "puzzlepiece.extension" }
        return icon
    }

    var displayTintHex: String {
        guard let tint, !tint.isEmpty else { return "8B5CF6" }
        return tint.replacingOccurrences(of: "#", with: "")
    }

    var permissionSummary: String {
        permissions.isEmpty ? L10n.t("无敏感权限") : permissions.map { L10n.t($0.displayName) }.joined(separator: " · ")
    }
}

// MARK: - 校验

enum PluginValidationError: LocalizedError {
    case unreadable
    case unsupportedSchema(Int)
    case invalidID
    case emptyName
    case emptyActions
    case duplicateActionID(String)
    case duplicateFieldID(String)
    case duplicateModuleID(String)
    case invalidFieldOptions(String)
    case missingPermission(PluginPermission, String)
    case missingField(String, String)
    case invalidTransform(String)
    case invalidScriptPath(String)
    case unsupportedInterpreter(String)
    case invalidLayout(String)
    case invalidCondition(String)
    case reservedFieldID(String)
    case resourceLimit(String)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "插件文件无法读取或不是合法 JSON。"
        case .unsupportedSchema(let version):
            return L10n.format("插件 schemaVersion %lld 不受支持；当前仅支持 %lld。", version, PluginManifest.currentSchemaVersion)
        case .invalidID:
            return "插件 id 必须是小写反向域名，例如 com.example.hello。"
        case .emptyName:
            return "插件 name 不能为空。"
        case .emptyActions:
            return "插件至少需要一个 action。"
        case .duplicateActionID(let id):
            return L10n.format("插件内 action id 重复：%@。", id)
        case .duplicateFieldID(let id):
            return L10n.format("插件内 field id 重复：%@。", id)
        case .duplicateModuleID(let id):
            return L10n.format("插件内模块 id 重复：%@。", id)
        case .invalidFieldOptions(let id):
            return L10n.format("下拉字段「%@」需要非空 options。", id)
        case .missingPermission(let permission, let action):
            return L10n.format("动作「%@」需要声明 %@ 权限。", action, L10n.t(permission.displayName))
        case .missingField(let action, let key):
            return L10n.format("动作「%@」缺少必填字段 %@。", action, key)
        case .invalidTransform(let mode):
            return L10n.format("不支持的 transform 模式：%@。", mode)
        case .invalidScriptPath(let path):
            return L10n.format("脚本路径必须是不含 .. 的相对路径：%@", path)
        case .unsupportedInterpreter(let value):
            return L10n.format("不支持的脚本解释器：%@", value)
        case .invalidLayout(let message):
            return L10n.format("布局无效：%@", L10n.t(message))
        case .invalidCondition(let message):
            return L10n.format("条件无效：%@", L10n.t(message))
        case .reservedFieldID(let id):
            return L10n.format("字段 id「%@」是保留字，请换一个名字（output / date / time / datetime / clipboard / uuid / home / username / os / app_version / plugin_dir / plugin_output / __output__）。", id)
        case .resourceLimit(let message):
            return L10n.format("插件清单超过资源上限：%@。", L10n.t(message))
        }
    }
}

private struct PluginValidationBudget {
    var fieldCount = 0
    var actionCount = 0
    var layoutNodeCount = 0
}

extension PluginManifest {
    static let transformModes: [String] = [
        "base64_encode", "base64_decode",
        "url_encode", "url_decode",
        "json_pretty", "uppercase", "lowercase", "trim",
    ]

    static let reservedFieldIDs: Set<String> = [
        "output", "date", "time", "datetime", "clipboard", "uuid",
        "home", "username", "os", "app_version", "__output__",
        "plugin_dir", "plugin_output",
    ]

    static let scriptInterpreters: Set<String> = [
        "sh", "bash", "zsh", "python3", "node", "swift", "ruby", "osascript",
    ]

    static let layoutKinds: Set<String> = [
        "vstack", "hstack", "grid", "field", "button",
        "text", "divider", "spacer", "output", "image",
    ]

    // 清单资源上限：防止合法但超大的清单拖垮校验与 UI 构建。
    static let maxModules = 24
    static let maxFieldsPerPage = 64
    static let maxTotalFields = 128
    static let maxActionsPerPage = 100
    static let maxTotalActions = 200
    static let maxLayoutNodes = 300
    static let maxScriptOps = 100
    static let maxStringLength = 20_000
    static let maxTotalStringLength = 200_000
    static let maxGridColumns = 12

    func validate() throws {
        guard schemaVersion >= 1, schemaVersion <= Self.currentSchemaVersion else {
            throw PluginValidationError.unsupportedSchema(schemaVersion)
        }
        let pattern = #"^[a-z0-9]+(\.[a-z0-9_-]+)+$"#
        guard id.range(of: pattern, options: .regularExpression) != nil else {
            throw PluginValidationError.invalidID
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginValidationError.emptyName
        }

        try validateStringLimits()

        var budget = PluginValidationBudget()
        try validatePage(
            fields: fields,
            actions: actions,
            layout: layout,
            allowEmptyActions: native != nil,
            budget: &budget
        )

        if let postInstall {
            try Self.validateRelativeScriptPath(postInstall)
            guard permissions.contains(.shell) else {
                throw PluginValidationError.missingPermission(.shell, "postInstall")
            }
        }

        if let native {
            guard native.apiVersion == 1 else {
                throw PluginValidationError.invalidLayout("原生插件 apiVersion 只支持 1")
            }
            try Self.validateRelativeScriptPath(native.dylib)
            guard native.dylib.hasSuffix(".dylib") else {
                throw PluginValidationError.invalidLayout("原生插件 dylib 必须是 .dylib")
            }
            guard native.entryClass.range(of: #"^[A-Za-z_][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else {
                throw PluginValidationError.invalidLayout("原生插件 entryClass 必须是合法的 Objective-C 类名")
            }
            guard permissions.contains(.native) else {
                throw PluginValidationError.missingPermission(.native, "native")
            }
            guard !native.modules.isEmpty else {
                throw PluginValidationError.invalidLayout("原生插件至少需要一个 module")
            }
            guard native.modules.count <= Self.maxModules else {
                throw PluginValidationError.resourceLimit(L10n.format("原生模块数量超过 %lld 个", Self.maxModules))
            }
            var nativeIDs = Set<String>()
            for module in native.modules {
                guard module.id.range(of: #"^[a-z0-9_-]+$"#, options: .regularExpression) != nil else {
                    throw PluginValidationError.invalidLayout(L10n.format("原生模块 id 必须是小写字母/数字/-/_：%@", module.id))
                }
                guard nativeIDs.insert(module.id).inserted else {
                    throw PluginValidationError.invalidLayout(L10n.format("原生模块 id 重复：%@", module.id))
                }
                guard !module.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw PluginValidationError.invalidLayout("原生模块 title 不能为空")
                }
            }
        }

        let moduleList = modules ?? []
        guard moduleList.count <= Self.maxModules else {
            throw PluginValidationError.resourceLimit(L10n.format("模块数量超过 %lld 个", Self.maxModules))
        }
        var moduleIDs = Set<String>()
        for module in moduleList {
            guard module.id.range(of: #"^[a-z0-9_-]+$"#, options: .regularExpression) != nil else {
                throw PluginValidationError.invalidLayout(L10n.format("模块 id 必须是小写字母/数字/-/_：%@", module.id))
            }
            guard moduleIDs.insert(module.id).inserted else {
                throw PluginValidationError.duplicateModuleID(module.id)
            }
            guard !module.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw PluginValidationError.invalidLayout("模块 title 不能为空")
            }
            // 每个模块的字段、动作、布局按主页面同样的规则校验（权限沿用 manifest 级声明）。
            try validatePage(
                fields: module.fields,
                actions: module.actions,
                layout: module.layout,
                allowEmptyActions: native != nil,
                budget: &budget
            )
        }
    }

    // MARK: 校验辅助

    private static func validateRelativeScriptPath(_ path: String) throws {
        let components = (path as NSString).pathComponents
        guard !path.hasPrefix("/"),
              !path.contains("\\"),
              !components.contains(".."),
              !path.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw PluginValidationError.invalidScriptPath(path)
        }
    }

    /// 遍历整份清单的所有字符串，限制单串长度与总字符数（含嵌套动作、模块、布局）。
    private func validateStringLimits() throws {
        var total = 0
        func walk(_ value: Any, depth: Int) throws {
            guard depth < 16 else { return }
            if let string = value as? String {
                guard string.count <= Self.maxStringLength else {
                    throw PluginValidationError.resourceLimit(L10n.format("单个字符串长度超过 %lld 字符", Self.maxStringLength))
                }
                total += string.count
                guard total <= Self.maxTotalStringLength else {
                    throw PluginValidationError.resourceLimit(L10n.format("清单字符串总长度超过 %lld 字符", Self.maxTotalStringLength))
                }
                return
            }
            let mirror = Mirror(reflecting: value)
            if mirror.displayStyle == .optional {
                if let child = mirror.children.first {
                    try walk(child.value, depth: depth + 1)
                }
                return
            }
            switch mirror.displayStyle {
            case .collection, .set, .dictionary, .struct, .class, .enum, .tuple:
                for child in mirror.children {
                    try walk(child.value, depth: depth + 1)
                }
            default:
                break
            }
        }
        try walk(self, depth: 0)
    }

    private func validatePage(
        fields: [PluginField],
        actions: [PluginAction],
        layout: PluginLayout?,
        allowEmptyActions: Bool,
        budget: inout PluginValidationBudget
    ) throws {
        if !allowEmptyActions, actions.isEmpty {
            throw PluginValidationError.emptyActions
        }
        guard actions.count <= Self.maxActionsPerPage else {
            throw PluginValidationError.resourceLimit(L10n.format("单页顶层动作数量超过 %lld 个", Self.maxActionsPerPage))
        }
        guard fields.count <= Self.maxFieldsPerPage else {
            throw PluginValidationError.resourceLimit(L10n.format("单页字段数量超过 %lld 个", Self.maxFieldsPerPage))
        }
        budget.fieldCount += fields.count
        guard budget.fieldCount <= Self.maxTotalFields else {
            throw PluginValidationError.resourceLimit(L10n.format("字段总数超过 %lld 个", Self.maxTotalFields))
        }

        var fieldIDs = Set<String>()
        for field in fields {
            guard !Self.reservedFieldIDs.contains(field.id) else {
                throw PluginValidationError.reservedFieldID(field.id)
            }
            guard fieldIDs.insert(field.id).inserted else {
                throw PluginValidationError.duplicateFieldID(field.id)
            }
            if field.resolvedKind == .select, (field.options ?? []).isEmpty {
                throw PluginValidationError.invalidFieldOptions(field.id)
            }
            if field.resolvedKind == .slider, let raw = field.defaultValue, !raw.isEmpty {
                guard let value = Double(raw), value.isFinite else {
                    throw PluginValidationError.invalidLayout(L10n.format("滑杆字段「%@」的 defaultValue 必须是有限数值", field.id))
                }
            }
        }

        var actionIDs = Set<String>()

        func validateCondition(_ condition: PluginCondition) throws {
            if condition.field == "__output__" { return }
            guard fieldIDs.contains(condition.field) else {
                throw PluginValidationError.invalidCondition(L10n.format("字段不存在：%@", condition.field))
            }
        }

        func validateAction(_ action: PluginAction, depth: Int = 0) throws {
            guard depth <= 5 else {
                throw PluginValidationError.invalidLayout("动作嵌套超过 5 层")
            }
            budget.actionCount += 1
            guard budget.actionCount <= Self.maxTotalActions else {
                throw PluginValidationError.resourceLimit(L10n.format("动作总数超过 %lld 个", Self.maxTotalActions))
            }
            guard actionIDs.insert(action.id).inserted else {
                throw PluginValidationError.duplicateActionID(action.id)
            }
            if let permission = action.requiredPermission,
               !permissions.contains(permission) {
                throw PluginValidationError.missingPermission(permission, action.title)
            }

            switch action.kind {
            case .openURL, .http:
                guard let url = action.url, !url.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "url")
                }
            case .openPath, .readFile, .writeFile:
                guard let path = action.path, !path.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "path")
                }
            case .openApp:
                guard let bundleId = action.bundleId, !bundleId.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "bundleId")
                }
            case .copy, .paste, .showText, .notify, .speak:
                guard action.text != nil else {
                    throw PluginValidationError.missingField(action.title, "text")
                }
            case .shell:
                guard let command = action.command, !command.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "command")
                }
            case .transform:
                guard let text = action.text, !text.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "text")
                }
                guard let mode = action.mode, Self.transformModes.contains(mode) else {
                    throw PluginValidationError.invalidTransform(action.mode ?? "")
                }
            case .script:
                guard action.input != nil || action.text != nil else {
                    throw PluginValidationError.missingField(action.title, "input")
                }
                guard let ops = action.ops, !ops.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "ops")
                }
                guard ops.count <= Self.maxScriptOps else {
                    throw PluginValidationError.resourceLimit(L10n.format("script op 数量超过 %lld 个", Self.maxScriptOps))
                }
            case .sequence:
                guard let steps = action.steps, !steps.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "steps")
                }
                for step in steps { try validateAction(step, depth: depth + 1) }
            case .branch:
                guard let condition = action.condition else {
                    throw PluginValidationError.missingField(action.title, "condition")
                }
                try validateCondition(condition)
                for step in (action.thenActions ?? []) + (action.elseActions ?? []) {
                    try validateAction(step, depth: depth + 1)
                }
            case .runShortcut:
                guard let shortcut = action.shortcut, !shortcut.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "shortcut")
                }
            case .runScript:
                guard let script = action.script, !script.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "script")
                }
                try Self.validateRelativeScriptPath(script)
                if let interpreter = action.interpreter {
                    guard Self.scriptInterpreters.contains(interpreter) else {
                        throw PluginValidationError.unsupportedInterpreter(interpreter)
                    }
                }
                if let arguments = action.arguments, arguments.count > 32 {
                    throw PluginValidationError.missingField(action.title, "arguments（最多 32 个）")
                }
            case .readClipboard, .chooseFile, .saveFile, .openSettings:
                break
            }
        }

        for action in actions {
            try validateAction(action)
        }

        var layoutFieldIDs = Set<String>()
        func validateLayout(_ layout: PluginLayout, depth: Int) throws {
            guard depth < 8 else {
                throw PluginValidationError.invalidLayout("嵌套层数超过 8 层")
            }
            budget.layoutNodeCount += 1
            guard budget.layoutNodeCount <= Self.maxLayoutNodes else {
                throw PluginValidationError.resourceLimit(L10n.format("布局节点总数超过 %lld 个", Self.maxLayoutNodes))
            }
            if let columns = layout.columns, !(1...Self.maxGridColumns).contains(columns) {
                throw PluginValidationError.invalidLayout(L10n.format("grid columns 必须在 1...%lld 之间", Self.maxGridColumns))
            }
            if let spacing = layout.spacing, !spacing.isFinite || spacing < 0 {
                throw PluginValidationError.invalidLayout("spacing 必须是有限非负数")
            }
            if let padding = layout.padding, !padding.isFinite || padding < 0 {
                throw PluginValidationError.invalidLayout("padding 必须是有限非负数")
            }
            switch layout.type {
            case .field:
                guard let id = layout.field, fieldIDs.contains(id) else {
                    throw PluginValidationError.invalidLayout(L10n.format("字段不存在：%@", layout.field ?? "nil"))
                }
                layoutFieldIDs.insert(id)
            case .button:
                guard let id = layout.action, actionIDs.contains(id) else {
                    throw PluginValidationError.invalidLayout(L10n.format("动作不存在：%@", layout.action ?? "nil"))
                }
            default:
                break
            }
            for child in layout.children ?? [] {
                try validateLayout(child, depth: depth + 1)
            }
        }

        if let layout {
            try validateLayout(layout, depth: 0)
            // 新格式不再兼容旧布局：字段必须全部出现在 layout 里
            let missing = fieldIDs.subtracting(layoutFieldIDs)
            if !missing.isEmpty {
                throw PluginValidationError.invalidLayout(
                    L10n.format("字段未放入 layout：%@", L10n.list(missing.sorted()))
                )
            }
        }
    }
}



extension PluginManifest {
    /// 展平所有嵌套动作（sequence / branch），深度与校验一致（<=5）。
    var allActions: [PluginAction] {
        Self.flattenActions(actions)
    }

    /// 递归展平任意一页的动作树（主页面或模块页面）；布局按钮可按 id 在整棵树中查找。
    static func flattenActions(_ actions: [PluginAction], depth: Int = 0) -> [PluginAction] {
        guard depth <= 5 else { return [] }
        return actions.flatMap { action in
            [action]
                + flattenActions(action.steps ?? [], depth: depth + 1)
                + flattenActions(action.thenActions ?? [], depth: depth + 1)
                + flattenActions(action.elseActions ?? [], depth: depth + 1)
        }
    }
}

// MARK: - 模板变量


enum PluginTemplate {
    static func render(
        _ template: String,
        values: [String: String],
        clipboard: String? = nil,
        now: Date = Date(),
        uuid: UUID = UUID()
    ) -> String {
        guard template.contains("{{"), template.contains("}}") else { return template }

        var output = ""
        var cursor = template.startIndex
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "zh_CN")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "zh_CN")
        timeFormatter.dateFormat = "HH:mm"

        let home = NSHomeDirectory()
        let userName = NSUserName()
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

        while cursor < template.endIndex {
            guard let open = template[cursor...].range(of: "{{") else {
                output.append(contentsOf: template[cursor...])
                break
            }
            output.append(contentsOf: template[cursor..<open.lowerBound])
            guard let close = template[open.upperBound...].range(of: "}}") else {
                output.append(contentsOf: template[open.lowerBound...])
                break
            }
            let raw = template[open.upperBound..<close.lowerBound]
            let key = raw.trimmingCharacters(in: .whitespaces)
            switch key {
            case "date": output += dateFormatter.string(from: now)
            case "time": output += timeFormatter.string(from: now)
            case "datetime": output += "\(dateFormatter.string(from: now)) \(timeFormatter.string(from: now))"
            case "uuid": output += uuid.uuidString
            case "clipboard": output += clipboard ?? ""
            case "home": output += home
            case "username": output += userName
            case "os": output += osVersion
            case "app_version": output += appVersion
            default: output += values[key] ?? "{{\(key)}}"
            }
            cursor = close.upperBound
        }
        return output
    }
}
