import Foundation

/// 主 App 与常驻 Agent 共享的状态键 / 通知名。
enum SharedKeys {
    static let suiteName = "local.toolbox.state"
    static let detailedDiagnostics = "diagnostics.detailed"
    /// 界面语言：system / zh-Hans / en。重启后生效。
    static let appLanguageKey = "appLanguage"

    /// 新：三主题（flat / frosted / custom）。旧键 `themeID`（apple / anime）仅用于迁移。
    static let themeKind = "themeKind"
    static let legacyThemeID = "themeID"
    static let accentHex = "accentHex"
    static let ballAutoHide = "panel.ballAutoHide"
    static let isCollapsed = "isCollapsed"
    static let originX = "originX"
    static let originY = "originY"
    static let hasOrigin = "hasOrigin"
    static let panelVisible = "panelVisible"
    static let panelWidth = "panelWidth"
    static let panelHeight = "panelHeight"
    static let panelHeightCustomized = "panelHeightCustomized"
    static let panelOpacity = "panelOpacity"
    static let panelRadius = "panelRadius"
    /// 旧版纯色背景，仅迁移用。
    static let panelBackgroundHex = "panelBackgroundHex"

    /// GitHub 更新检查是否包含 `x.y.z-beta.xx` 预发布测试版。
    static let includeBetaUpdates = "update.includeBeta"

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
    static let showAISettingsNotification = "local.toolbox.showAISettings"
    static let aiKeySavedNotification = "local.toolbox.aiKeySaved"
    static let aiHasKey = "ai.hasKey"
    static let aiConfigChangedNotification = "local.toolbox.aiConfigChanged"
    static let pluginsChangedNotification = "local.toolbox.pluginsChanged"

    static func moduleEnabledKey(_ moduleID: String) -> String {
        "module.\(moduleID).enabled"
    }
}

// MARK: - 数值读取（兼容 `defaults` 写入的整数/浮点）

extension UserDefaults {
    func number(forKey key: String) -> Double? {
        (object(forKey: key) as? NSNumber)?.doubleValue
    }

    func boolean(forKey key: String) -> Bool? {
        (object(forKey: key) as? NSNumber)?.boolValue
    }
}
