import Foundation

// MARK: - 插件协议（schemaVersion = 1）
//
// 一个插件就是一个 JSON 文件（后缀 .toolboxplugin），结构见 docs/PLUGIN-SPEC.md。
// 宿主只解释声明式的字段与动作，不执行任意 Swift 代码。

enum PluginPermission: String, Codable, CaseIterable, Hashable {
    case network
    case clipboard
    case files
    case shell

    var displayName: String {
        switch self {
        case .network: return "网络"
        case .clipboard: return "剪贴板"
        case .files: return "文件"
        case .shell: return "Shell"
        }
    }
}

struct PluginField: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case text
        case textarea
        case number
        case secret
    }

    let id: String
    let label: String
    var placeholder: String?
    var kind: Kind?
    var defaultValue: String?

    var resolvedKind: Kind { kind ?? .text }
}

struct PluginAction: Codable, Identifiable, Hashable {
    enum Kind: String, Codable {
        case openURL = "open_url"
        case openPath = "open_path"
        case copy
        case paste
        case showText = "show_text"
        case http
        case shell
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

    var method: String?
    var headers: [String: String]?
    var body: String?
    var output: Output?

    var requiredPermission: PluginPermission? {
        switch kind {
        case .http: return .network
        case .shell: return .shell
        case .copy, .paste: return .clipboard
        case .openPath: return .files
        case .openURL, .showText: return nil
        }
    }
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

    var displayIcon: String {
        guard let icon, !icon.isEmpty else { return "puzzlepiece.extension" }
        return icon
    }

    var displayTintHex: String {
        guard let tint, !tint.isEmpty else { return "8B5CF6" }
        return tint.replacingOccurrences(of: "#", with: "")
    }

    var permissionSummary: String {
        permissions.isEmpty ? "无敏感权限" : permissions.map(\.displayName).joined(separator: " · ")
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
    case missingPermission(PluginPermission, String)
    case missingField(String, String)

    var errorDescription: String? {
        switch self {
        case .unreadable:
            return "插件文件无法读取或不是合法 JSON。"
        case .unsupportedSchema(let version):
            return "插件 schemaVersion \(version) 高于当前支持的 \(PluginManifest.currentSchemaVersion)。"
        case .invalidID:
            return "插件 id 必须是小写反向域名，例如 com.example.hello。"
        case .emptyName:
            return "插件 name 不能为空。"
        case .emptyActions:
            return "插件至少需要一个 action。"
        case .duplicateActionID(let id):
            return "插件内 action id 重复：\(id)。"
        case .missingPermission(let permission, let action):
            return "动作「\(action)」需要声明 \(permission.displayName) 权限。"
        case .missingField(let action, let key):
            return "动作「\(action)」缺少必填字段 \(key)。"
        }
    }
}

extension PluginManifest {
    func validate() throws {
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw PluginValidationError.unsupportedSchema(schemaVersion)
        }
        let pattern = #"^[a-z0-9]+(\.[a-z0-9_-]+)+$"#
        guard id.range(of: pattern, options: .regularExpression) != nil else {
            throw PluginValidationError.invalidID
        }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PluginValidationError.emptyName
        }
        guard !actions.isEmpty else {
            throw PluginValidationError.emptyActions
        }

        var seen = Set<String>()
        for action in actions {
            guard seen.insert(action.id).inserted else {
                throw PluginValidationError.duplicateActionID(action.id)
            }
            if let permission = action.requiredPermission,
               !permissions.contains(permission) {
                throw PluginValidationError.missingPermission(permission, action.title)
            }
            switch action.kind {
            case .openURL:
                guard let url = action.url, !url.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "url")
                }
            case .openPath:
                guard let path = action.path, !path.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "path")
                }
            case .copy, .paste, .showText:
                guard action.text != nil else {
                    throw PluginValidationError.missingField(action.title, "text")
                }
            case .shell:
                guard let command = action.command, !command.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "command")
                }
            case .http:
                guard let url = action.url, !url.isEmpty else {
                    throw PluginValidationError.missingField(action.title, "url")
                }
            }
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
            default: output += values[key] ?? "{{\(key)}}"
            }
            cursor = close.upperBound
        }
        return output
    }
}
