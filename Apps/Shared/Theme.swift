import AppKit
import SwiftUI

// MARK: - 颜色工具

extension Color {
    /// 严格解析 6 位 RGB 十六进制色值：允许首尾空白与一个前导 `#`，其余必须是 6 位十六进制。
    /// 8 位 RGBA / 3 位简写 / 非法字符一律返回 nil，不再把 8 位值截断成低 24 位（C08-08）。
    /// 所有颜色入口（`Color(hexValue:)`、`ThemeTokens.resolved`）都应复用它，保证校验与渲染一致。
    static func parseHexRGB(_ raw: String) -> Color? {
        var body = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("#") { body.removeFirst() }
        guard body.count == 6,
              body.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let value = UInt32(body, radix: 16)
        else { return nil }
        return Color(hex: value)
    }

    /// 兼容入口：使用与 `ThemeTokens.resolved` 相同的严格规则；非法色值回退到 `fallback`。
    init(hexValue: String, fallback: UInt32 = 0x000000) {
        self = Color.parseHexRGB(hexValue) ?? Color(hex: fallback)
    }

    init(hex: UInt32, opacity: Double = 1) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: opacity)
    }

    /// 明暗自适应颜色：同一 token 在浅色 / 深色外观下取不同值。
    static func adaptive(light: Color, dark: Color) -> Color {
        let lightNS = NSColor(light)
        let darkNS = NSColor(dark)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return isDark ? darkNS : lightNS
        })
    }
}

// MARK: - 主题

enum ThemeKind: String, CaseIterable, Codable {
    case flat
    case frosted
    case custom

    var displayName: String {
        switch self {
        case .flat: return "扁平化"
        case .frosted: return "毛玻璃"
        case .custom: return "自定义"
        }
    }

    var tagline: String {
        switch self {
        case .flat: return "纯色表面 · 利落留白"
        case .frosted: return "系统柔光 · 半透明"
        case .custom: return "自选背景 · 圆角与字体"
        }
    }

    var next: ThemeKind {
        let all = ThemeKind.allCases
        let index = all.firstIndex(of: self) ?? 0
        return all[(index + 1) % all.count]
    }
}

extension ThemeKind {
    /// 读取主题；兼容旧版 `themeID`（apple → 扁平化，anime → 自定义）。
    static func load(from defaults: UserDefaults?) -> ThemeKind {
        guard let defaults else { return .frosted }
        if let raw = defaults.string(forKey: SharedKeys.themeKind) {
            // 旧版存的是 "liquid"，统一迁移到毛玻璃
            if raw == "liquid" { return .frosted }
            if let kind = ThemeKind(rawValue: raw) { return kind }
        }
        if let legacy = defaults.string(forKey: SharedKeys.legacyThemeID) {
            switch legacy {
            case "apple": return .flat
            case "anime": return .custom
            default: break
            }
        }
        return .frosted
    }

    func save(to defaults: UserDefaults?) {
        defaults?.set(rawValue, forKey: SharedKeys.themeKind)
    }
}

/// 面板底板类型。毛玻璃走系统 `NSVisualEffectView`，
/// 其他情况自动降级成毛玻璃 + 高光叠加。
enum BackdropStyle {
    case solid(Color)
    case gradient([Color])
    case material(NSVisualEffectView.Material)
}

enum CustomFontChoice: String, CaseIterable, Codable {
    case system
    case rounded
    case serif
    case monospaced

    var displayName: String {
        switch self {
        case .system: return "默认"
        case .rounded: return "圆角"
        case .serif: return "衬线"
        case .monospaced: return "等宽"
        }
    }

    var design: Font.Design {
        switch self {
        case .system: return .default
        case .rounded: return .rounded
        case .serif: return .serif
        case .monospaced: return .monospaced
        }
    }
}

/// 自定义主题的可配置项。
struct CustomThemeConfig: Equatable {
    var usesGradient: Bool
    var topHex: String
    var bottomHex: String
    var radius: Double
    var opacity: Double
    var font: CustomFontChoice

    static let `default` = CustomThemeConfig(
        usesGradient: true,
        topHex: "FFF6F9",
        bottomHex: "F0E8FF",
        radius: 20,
        opacity: 1,
        font: .rounded
    )

    struct Preset: Identifiable {
        let id: String
        let name: String
        let config: CustomThemeConfig
    }

    static let presets: [Preset] = [
        Preset(id: "anime", name: "二次元", config: CustomThemeConfig(
            usesGradient: true, topHex: "FFF6F9", bottomHex: "F0E8FF",
            radius: 20, opacity: 1, font: .rounded
        )),
        Preset(id: "sunset", name: "日落", config: CustomThemeConfig(
            usesGradient: true, topHex: "FFF3E8", bottomHex: "FFD9C4",
            radius: 22, opacity: 1, font: .system
        )),
        Preset(id: "forest", name: "森林", config: CustomThemeConfig(
            usesGradient: true, topHex: "EDF8F1", bottomHex: "D6EFE2",
            radius: 20, opacity: 1, font: .system
        )),
        Preset(id: "ocean", name: "海洋", config: CustomThemeConfig(
            usesGradient: true, topHex: "EAF5FF", bottomHex: "D8E9FF",
            radius: 22, opacity: 1, font: .rounded
        )),
        Preset(id: "paper", name: "纸白", config: CustomThemeConfig(
            usesGradient: false, topHex: "F7F7F9", bottomHex: "F7F7F9",
            radius: 16, opacity: 1, font: .system
        )),
        Preset(id: "ink", name: "墨黑", config: CustomThemeConfig(
            usesGradient: true, topHex: "232226", bottomHex: "151419",
            radius: 20, opacity: 1, font: .system
        )),
    ]

    static func load(from defaults: UserDefaults?) -> CustomThemeConfig {
        var config = CustomThemeConfig.default
        guard let defaults else { return config }

        if let raw = defaults.string(forKey: SharedKeys.customTopHex) {
            config.topHex = raw
        }
        if let raw = defaults.string(forKey: SharedKeys.customBottomHex) {
            config.bottomHex = raw
        }
        if let usesGradient = defaults.boolean(forKey: SharedKeys.customUsesGradient) {
            config.usesGradient = usesGradient
        }
        if let radius = defaults.number(forKey: SharedKeys.customRadius) {
            config.radius = min(max(radius, 8), 32)
        }
        if let opacity = defaults.number(forKey: SharedKeys.customOpacity) {
            config.opacity = min(max(opacity, 0.6), 1)
        }
        if let raw = defaults.string(forKey: SharedKeys.customFont),
           let font = CustomFontChoice(rawValue: raw) {
            config.font = font
        }
        return config
    }

    func save(to defaults: UserDefaults?) {
        guard let defaults else { return }
        defaults.set(topHex, forKey: SharedKeys.customTopHex)
        defaults.set(bottomHex, forKey: SharedKeys.customBottomHex)
        defaults.set(usesGradient, forKey: SharedKeys.customUsesGradient)
        defaults.set(Double(radius), forKey: SharedKeys.customRadius)
        defaults.set(Double(opacity), forKey: SharedKeys.customOpacity)
        defaults.set(font.rawValue, forKey: SharedKeys.customFont)
    }
}

// MARK: - Theme tokens

/// 图标块风格：
/// - `soft`：浅色底 + 主题色图标，克制、原生。
/// - `solid`：渐变底 + 白色图标 + 一点点硬投影，贴纸感。
enum TileStyle {
    case soft
    case solid
}

/// 面板尺寸的唯一事实源：设置页、运行期、文档都必须引用这里。
enum PanelMetrics {
    static let width: CGFloat = 428
    static let minHeight: CGFloat = 360
    static let maxHeight: CGFloat = 640
    static let defaultHeight: CGFloat = 428

    /// 区分“用户主动调过”和“旧版本默认值”：未调过的旧用户迁移到新默认 560。
    static func resolvedHeight(saved: CGFloat?, customized: Bool) -> CGFloat {
        guard customized, let saved else { return defaultHeight }
        return min(max(saved, minHeight), maxHeight)
    }
}

/// 视图唯一可读的视觉层。所有颜色 / 圆角 / 阴影 / 弹簧参数都从这里取。
struct ThemeTokens {
    var kind: ThemeKind
    var panelSize: CGSize
    var ballSize: CGFloat
    var cornerRadius: CGFloat
    var opacity: Double

    // 底板
    var backdrop: BackdropStyle
    var panelTint: AnyShapeStyle?
    var panelHighlight: Color

    // 文字与描边
    var accent: Color
    var primaryText: Color
    var secondaryText: Color
    var tertiaryText: Color
    var borderColor: Color
    var borderWidth: CGFloat
    var divider: Color

    // 卡片 / 输入框
    var cardFill: AnyShapeStyle
    var cardFillHover: AnyShapeStyle
    var cardBorder: Color
    var cardBorderWidth: CGFloat
    var cardShadow: Color
    var cardShadowRadius: CGFloat
    var cardShadowY: CGFloat
    var cardRadius: CGFloat
    var chipRadius: CGFloat
    var fieldFill: AnyShapeStyle

    // 强调
    var accentFill: AnyShapeStyle
    var accentShadow: Color
    var chipBackground: Color

    // 旧字段（兼容）

    // 质感
    var tileStyle: TileStyle
    var tileCornerRatio: CGFloat
    var hoverScale: CGFloat
    var hoverBorderOpacity: Double
    var cardGlow: Bool
    var ballSymbol: String

    var fontDesign: Font.Design
    var expandSpring: Spring
    var collapseSpring: Spring

    var isFlat: Bool {
        if case .solid = backdrop { return true }
        return false
    }

    static func tokens(
        for kind: ThemeKind,
        accentHex: String? = nil,
        custom: CustomThemeConfig = .default,
        cornerRadius: CGFloat? = nil,
        opacity: Double = 1,
        panelHeight: CGFloat? = nil
    ) -> ThemeTokens {
        let side = min(max(panelHeight ?? PanelMetrics.defaultHeight, PanelMetrics.minHeight), PanelMetrics.maxHeight)
        // 展开态固定正方形：宽高同源
        let size = CGSize(width: side, height: side)

        switch kind {
        case .flat:
            return flatTokens(
                accentHex: accentHex,
                cornerRadius: cornerRadius ?? 16,
                opacity: opacity,
                size: size
            )
        case .frosted:
            return frostedTokens(
                accentHex: accentHex,
                cornerRadius: cornerRadius ?? 24,
                opacity: opacity,
                size: size
            )
        case .custom:
            return customTokens(config: custom, accentHex: accentHex, size: size)
        }
    }

    // MARK: 扁平化

    private static func flatTokens(
        accentHex: String?,
        cornerRadius: CGFloat,
        opacity: Double,
        size: CGSize
    ) -> ThemeTokens {
        let accentColor = resolved(accentHex) ?? Color(hex: 0x0071E3)
        let background = Color.adaptive(light: Color(hex: 0xF4F4F7), dark: Color(hex: 0x1B1B1E))
        let cardFill = Color.adaptive(light: Color.white, dark: Color(hex: 0x2B2B2F))
        let cardHover = Color.adaptive(light: Color(hex: 0xFBFBFD), dark: Color(hex: 0x343438))

        return ThemeTokens(
            kind: .flat,
            panelSize: size,
            ballSize: 56,
            cornerRadius: cornerRadius,
            opacity: opacity,
            backdrop: .solid(background),
            panelTint: nil,
            panelHighlight: Color.adaptive(light: Color.white.opacity(0.55), dark: Color.white.opacity(0.10)),
            accent: accentColor,
            primaryText: .primary,
            secondaryText: .secondary,
            tertiaryText: Color.secondary.opacity(0.62),
            borderColor: Color.primary.opacity(0.09),
            borderWidth: 0.5,
            divider: Color.primary.opacity(0.075),
            cardFill: AnyShapeStyle(cardFill),
            cardFillHover: AnyShapeStyle(cardHover),
            cardBorder: Color.primary.opacity(0.07),
            cardBorderWidth: 0.5,
            cardShadow: Color.adaptive(light: Color.black.opacity(0.05), dark: Color.black.opacity(0.28)),
            cardShadowRadius: 8,
            cardShadowY: 3,
            cardRadius: 12,
            chipRadius: 10,
            fieldFill: AnyShapeStyle(Color.adaptive(light: Color.black.opacity(0.035), dark: Color.white.opacity(0.08))),
            accentFill: AnyShapeStyle(accentColor.gradient),
            accentShadow: accentColor.opacity(0.30),
            chipBackground: accentColor.opacity(0.10),
            tileStyle: .soft,
            tileCornerRatio: 0.29,
            hoverScale: 1.012,
            hoverBorderOpacity: 0.22,
            cardGlow: false,
            ballSymbol: "square.grid.2x2.fill",
            fontDesign: .default,
            expandSpring: Spring(duration: 0.22, bounce: 0.08),
            collapseSpring: Spring(duration: 0.22, bounce: 0.06)
        )
    }

    // MARK: 毛玻璃

    private static func frostedTokens(
        accentHex: String?,
        cornerRadius: CGFloat,
        opacity: Double,
        size: CGSize
    ) -> ThemeTokens {
        let accentColor = resolved(accentHex) ?? Color(hex: 0x0A84FF)

        return ThemeTokens(
            kind: .frosted,
            panelSize: size,
            ballSize: 56,
            cornerRadius: cornerRadius,
            opacity: opacity,
            // 系统毛玻璃 + 极薄白雾，兼顾透光和文字对比度
            backdrop: .material(.hudWindow),
            panelTint: AnyShapeStyle(
                Color.adaptive(
                    light: Color.white.opacity(0.10),
                    dark: Color.white.opacity(0.06)
                )
            ),
            panelHighlight: Color.adaptive(light: Color.white.opacity(0.88), dark: Color.white.opacity(0.24)),
            accent: accentColor,
            primaryText: .primary,
            secondaryText: .secondary,
            tertiaryText: Color.secondary.opacity(0.62),
            borderColor: Color.adaptive(light: Color.white.opacity(0.62), dark: Color.white.opacity(0.20)),
            borderWidth: 0.8,
            divider: Color.adaptive(light: Color.white.opacity(0.42), dark: Color.white.opacity(0.16)),
            cardFill: AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.adaptive(light: Color.white.opacity(0.56), dark: Color.white.opacity(0.16)),
                        Color.adaptive(light: Color.white.opacity(0.30), dark: Color.white.opacity(0.08)),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            ),
            cardFillHover: AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.adaptive(light: Color.white.opacity(0.72), dark: Color.white.opacity(0.24)),
                        Color.adaptive(light: Color.white.opacity(0.46), dark: Color.white.opacity(0.14)),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            ),
            cardBorder: Color.adaptive(light: Color.white.opacity(0.55), dark: Color.white.opacity(0.16)),
            cardBorderWidth: 0.6,
            cardShadow: Color.adaptive(light: Color.black.opacity(0.10), dark: Color.black.opacity(0.38)),
            cardShadowRadius: 16,
            cardShadowY: 6,
            cardRadius: 18,
            chipRadius: 12,
            fieldFill: AnyShapeStyle(Color.adaptive(light: Color.white.opacity(0.48), dark: Color.white.opacity(0.12))),
            accentFill: AnyShapeStyle(accentColor.gradient),
            accentShadow: accentColor.opacity(0.40),
            chipBackground: accentColor.opacity(0.11),
            tileStyle: .soft,
            tileCornerRatio: 0.31,
            hoverScale: 1.018,
            hoverBorderOpacity: 0.42,
            cardGlow: false,
            ballSymbol: "square.grid.2x2.fill",
            fontDesign: .default,
            expandSpring: Spring(duration: 0.24, bounce: 0.06),
            collapseSpring: Spring(duration: 0.24, bounce: 0.06)
        )
    }

    // MARK: 自定义

    private static func customTokens(
        config: CustomThemeConfig,
        accentHex: String?,
        size: CGSize
    ) -> ThemeTokens {
        let accentColor = resolved(accentHex) ?? Color(hex: 0xF0568C)
        let top = resolved(config.topHex) ?? Color(hex: 0xFFF6F9)
        let bottom = resolved(config.bottomHex) ?? top
        let lightBackground = blendedIsLight(top: config.topHex, bottom: config.usesGradient ? config.bottomHex : config.topHex)

        let primary: Color = lightBackground ? Color(hex: 0x1D1D1F) : Color(hex: 0xF5F5F7)
        let secondary: Color = lightBackground ? Color(hex: 0x6E6E73) : Color.white.opacity(0.72)
        let tertiary: Color = lightBackground ? Color(hex: 0x9A9AA0) : Color.white.opacity(0.42)
        let hairline: Color = lightBackground ? Color.black.opacity(0.10) : Color.white.opacity(0.14)

        let cardFill: AnyShapeStyle = lightBackground
            ? AnyShapeStyle(
                LinearGradient(
                    colors: [Color.black.opacity(0.050), Color.black.opacity(0.028)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            : AnyShapeStyle(
                LinearGradient(
                    colors: [Color.white.opacity(0.14), Color.white.opacity(0.09)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        let cardHover: AnyShapeStyle = lightBackground
            ? AnyShapeStyle(
                LinearGradient(
                    colors: [Color.black.opacity(0.080), Color.black.opacity(0.050)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            : AnyShapeStyle(
                LinearGradient(
                    colors: [Color.white.opacity(0.20), Color.white.opacity(0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )

        return ThemeTokens(
            kind: .custom,
            panelSize: size,
            ballSize: 56,
            cornerRadius: CGFloat(config.radius),
            opacity: min(max(config.opacity, 0.6), 1),
            backdrop: config.usesGradient ? .gradient([top, bottom]) : .solid(top),
            panelTint: nil,
            panelHighlight: lightBackground ? Color.white.opacity(0.55) : Color.white.opacity(0.12),
            accent: accentColor,
            primaryText: primary,
            secondaryText: secondary,
            tertiaryText: tertiary,
            borderColor: hairline,
            borderWidth: 0.5,
            divider: hairline.opacity(0.85),
            cardFill: cardFill,
            cardFillHover: cardHover,
            cardBorder: hairline,
            cardBorderWidth: 0.5,
            cardShadow: lightBackground ? Color.black.opacity(0.07) : Color.black.opacity(0.38),
            cardShadowRadius: 12,
            cardShadowY: 5,
            cardRadius: 16,
            chipRadius: 12,
            fieldFill: AnyShapeStyle(lightBackground ? Color.black.opacity(0.045) : Color.white.opacity(0.12)),
            accentFill: AnyShapeStyle(accentColor.gradient),
            accentShadow: accentColor.opacity(0.38),
            chipBackground: accentColor.opacity(0.12),
            tileStyle: .solid,
            tileCornerRatio: 0.31,
            hoverScale: 1.02,
            hoverBorderOpacity: 0.40,
            cardGlow: true,
            ballSymbol: "square.grid.2x2.fill",
            fontDesign: config.font.design,
            expandSpring: Spring(duration: 0.24, bounce: 0.12),
            collapseSpring: Spring(duration: 0.24, bounce: 0.10)
        )
    }

    // MARK: 工具

    static func resolved(_ hex: String?) -> Color? {
        guard let hex else { return nil }
        return Color.parseHexRGB(hex)
    }

    static func isLight(_ color: Color) -> Bool {
        let ns = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        let luminance = 0.299 * ns.redComponent + 0.587 * ns.greenComponent + 0.114 * ns.blueComponent
        return luminance > 0.62
    }

    static func isLightHex(_ hex: String) -> Bool {
        guard let color = resolved(hex) else { return true }
        return isLight(color)
    }

    private static func blendedIsLight(top: String, bottom: String) -> Bool {
        isLightHex(top) && isLightHex(bottom)
    }
}
