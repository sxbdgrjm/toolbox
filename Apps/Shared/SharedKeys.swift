import Foundation

/// 主 App 与常驻 Agent 共享的状态键 / 通知名。
enum SharedKeys {
    static let suiteName = "local.toolbox.state"

    /// 新：三主题（flat / liquid / custom）。旧键 `themeID`（apple / anime）仅用于迁移。
    static let themeKind = "themeKind"
    static let legacyThemeID = "themeID"
    static let accentHex = "accentHex"
    static let isCollapsed = "isCollapsed"
    static let originX = "originX"
    static let originY = "originY"
    static let hasOrigin = "hasOrigin"
    static let panelVisible = "panelVisible"
    static let panelWidth = "panelWidth"
    static let panelHeight = "panelHeight"
    static let panelOpacity = "panelOpacity"
    static let panelRadius = "panelRadius"
    /// 旧版纯色背景，仅迁移用。
    static let panelBackgroundHex = "panelBackgroundHex"

    // 自定义主题
    static let customTopHex = "custom.topHex"
    static let customBottomHex = "custom.bottomHex"
    static let customUsesGradient = "custom.usesGradient"
    static let customRadius = "custom.radius"
    static let customOpacity = "custom.opacity"
    static let customFont = "custom.font"

    static let showPanelNotification = "local.toolbox.showPanel"
    static let togglePanelNotification = "local.toolbox.togglePanel"
    static let themeChangedNotification = "local.toolbox.themeChanged"
    static let modulesChangedNotification = "local.toolbox.modulesChanged"
    static let panelVisibilityChangedNotification = "local.toolbox.panelVisibilityChanged"
    static let showSettingsNotification = "local.toolbox.showSettings"
    static let aiKeyNotification = "local.toolbox.aiKey"
    static let aiKeySavedNotification = "local.toolbox.aiKeySaved"
    static let aiHasKey = "ai.hasKey"

    static func moduleEnabledKey(_ moduleID: String) -> String {
        "module.\(moduleID).enabled"
    }
}
