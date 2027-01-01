import SwiftUI

/// 模块目录的唯一事实源：Agent 与主设置页都从这里读名称/副标题/图标/开关 key。
/// 新增模块时只改这里，避免 README 与 UI 各写一份文案。
enum ModuleKind: String, CaseIterable, Identifiable {
    case paste
    case launcher
    case calculator
    case timer
    case alarm
    case ai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paste: return "文本模板"
        case .launcher: return "快速启动"
        case .calculator: return "计算器"
        case .timer: return "计时器"
        case .alarm: return "闹钟"
        case .ai: return "AI 助手"
        }
    }

    var homeSubtitle: String {
        switch self {
        case .paste: return "保存常用文本，复制或直接粘贴"
        case .launcher: return "网页 · 文件 · 文件夹"
        case .calculator: return "四则运算 · 百分比 · 括号"
        case .timer: return "秒表 · 倒计时 · 到点提醒"
        case .alarm: return "倒计时 · 定时 · 每周循环"
        case .ai: return "Markdown · 流式 · 联网搜索"
        }
    }

    var symbol: String {
        switch self {
        case .paste: return "doc.text"
        case .launcher: return "square.grid.2x2"
        case .calculator: return "function"
        case .timer: return "timer"
        case .alarm: return "alarm"
        case .ai: return "sparkles"
        }
    }

    var tint: Color {
        switch self {
        case .paste: return Color(hex: 0xF0568C)
        case .launcher: return Color(hex: 0x2BB3D6)
        case .calculator: return Color(hex: 0xF59E0B)
        case .timer: return Color(hex: 0x10B981)
        case .alarm: return Color(hex: 0xF97316)
        case .ai: return Color(hex: 0x8B5CF6)
        }
    }

    var moduleID: String {
        switch self {
        case .paste: return "com.toolbox.paste"
        case .launcher: return "com.toolbox.launcher"
        case .calculator: return "com.toolbox.calc"
        case .timer: return "com.toolbox.timer"
        case .alarm: return "com.toolbox.alarm"
        case .ai: return "com.toolbox.ai"
        }
    }
}

/// 首页仅保存内置模块 ID，插件仍由 PluginStore 独立管理。
struct HomeLayout: Equatable {
    var order: [String]
    var pinned: Set<String>
    var colors: [String: String]

    init(_ defaults: UserDefaults? = nil) {
        let known = ModuleKind.allCases.map(\.moduleID)
        var seen = Set<String>()
        order = ((defaults?.stringArray(forKey: "module.home.order") ?? []) + known)
            .filter { known.contains($0) && seen.insert($0).inserted }
        pinned = Set(defaults?.stringArray(forKey: "module.home.pinned") ?? []).intersection(known)
        colors = (defaults?.dictionary(forKey: "module.home.colors") as? [String: String] ?? [:])
            .filter { known.contains($0.key) && Color.parseHexRGB($0.value) != nil }
    }

    var modules: [ModuleKind] {
        let ids = order.filter(pinned.contains) + order.filter { !pinned.contains($0) }
        return ids.compactMap { id in ModuleKind.allCases.first { $0.moduleID == id } }
    }

    func tint(_ kind: ModuleKind) -> Color {
        colors[kind.moduleID].map { Color(hexValue: $0) } ?? kind.tint
    }

    mutating func togglePin(_ id: String) {
        guard order.contains(id) else { return }
        if !pinned.insert(id).inserted { pinned.remove(id) }
    }

    mutating func move(_ id: String, to target: String) -> Bool {
        var ids = modules.map(\.moduleID)
        guard let from = ids.firstIndex(of: id), let to = ids.firstIndex(of: target),
              from != to, pinned.contains(id) == pinned.contains(target) else { return false }
        ids.remove(at: from)
        ids.insert(id, at: to)
        order = ids
        return true
    }

    func save(_ defaults: UserDefaults?, notify: Bool = true) {
        defaults?.set(order, forKey: "module.home.order")
        defaults?.set(pinned.sorted(), forKey: "module.home.pinned")
        defaults?.set(colors, forKey: "module.home.colors")
        guard notify else { return }
        DistributedNotificationCenter.default().post(name: .init(SharedKeys.modulesChangedNotification), object: nil)
    }
}
