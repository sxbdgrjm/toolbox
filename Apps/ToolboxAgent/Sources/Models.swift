import Combine
import Foundation
import SwiftUI

// MARK: - 模块

// MARK: - 状态

final class PanelModel: ObservableObject {
    let calculationHistory = CalculationHistory()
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
    @Published var wheelSelection: ModuleKind?
    @Published var isCollapsed: Bool = false
    @Published var isTransitioning: Bool = false
    @Published var activeModule: ModuleKind?
    @Published var activePluginID: String?
    @Published var activePluginPageID: String?
    @Published var activeNativeModuleID: String?
    @Published var isManagingModules: Bool = false
    @Published var isSearching: Bool = false
    @Published var pendingTemplate: TemplatePlan?
    @Published var searchQuery: String = ""

    @Published var home = HomeLayout()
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
    var ballHover: (Bool) -> Void = { _ in }
    var openModule: (ModuleKind) -> Void = { _ in }
    var toggleForm: () -> Void = {}
    var cycleTheme: () -> Void = {}
    var insertTemplate: (TextTemplate) -> Void = { _ in }
    var finishTemplate: (TemplatePlan, [String: String]) -> Void = { _, _ in }
    var paste: (String) -> Void = { _ in }
    var requestPermission: () -> Void = {}
    var openMainApp: () -> Void = {}
    var hidePanel: () -> Void = {}
    var showPanel: () -> Void = {}
    var becomeKey: () -> Void = {}
    var resignKey: () -> Void = {}
    var moveModule: (ModuleKind, ModuleKind) -> Void = { _, _ in }
    var togglePin: (ModuleKind) -> Void = { _ in }
    var setModuleEnabled: (ModuleKind, Bool) -> Void = { _, _ in }
    var quit: () -> Void = {}
}
