import Combine
import Foundation
import SwiftUI

// MARK: - 模块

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

// MARK: - 状态

final class PanelModel: ObservableObject {
    @Published var accessibilityGranted: Bool = false
    @Published var statusText: String?
    @Published var hasAPIKey: Bool = false

    private var statusClearWorkItem: DispatchWorkItem?
    @Published var themeKind: ThemeKind = .frosted
    @Published var customConfig = CustomThemeConfig.default
    @Published var accentHex: String?
    @Published var panelOpacity: Double = 1
    @Published var panelRadius: CGFloat?
    @Published var panelHeight: CGFloat?
    @Published var isCollapsed: Bool = false
    @Published var isTransitioning: Bool = false
    @Published var activeModule: ModuleKind?
    @Published var isManagingModules: Bool = false
    @Published var isSearching: Bool = false
    @Published var searchQuery: String = ""

    @Published var enabledModuleIDs: Set<String> = Set(ModuleKind.allCases.map { $0.moduleID })

    func isModuleEnabled(_ kind: ModuleKind) -> Bool {
        enabledModuleIDs.contains(kind.moduleID)
    }

    /// 底栏状态：默认 2.5s 后自动清除，避免上一次「已粘贴」一直挂着。
    func setStatus(_ text: String, autoClear: TimeInterval = 2.5) {
        statusText = text
        statusClearWorkItem?.cancel()
        guard autoClear > 0 else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.statusText == text else { return }
            self.statusText = nil
        }
        statusClearWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + autoClear, execute: item)
    }

    var theme: ThemeTokens {
        ThemeTokens.tokens(
            for: themeKind,
            accentHex: accentHex,
            custom: customConfig,
            cornerRadius: panelRadius,
            opacity: panelOpacity,
            panelHeight: panelHeight
        )
    }
}

/// 视图 → 控制器 的动作通道，避免 SwiftUI 视图直接持有窗口。
final class PanelActions {
    var toggleForm: () -> Void = {}
    var cycleTheme: () -> Void = {}
    var paste: (String) -> Void = { _ in }
    var requestPermission: () -> Void = {}
    var openMainApp: () -> Void = {}
    var hidePanel: () -> Void = {}
    var showPanel: () -> Void = {}
    var becomeKey: () -> Void = {}
    var resignKey: () -> Void = {}
    var setModuleEnabled: (ModuleKind, Bool) -> Void = { _, _ in }
    var quit: () -> Void = {}
}
