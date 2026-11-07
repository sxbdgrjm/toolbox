import AppKit
import SwiftUI

// MARK: - 对比度辅助（保证浅色强调色上的文字可读）

enum SettingsContrast {
    /// 在给定底色上返回可读的前景色（深色 / 白色）。
    static func foreground(on color: Color) -> Color {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.white
        let luminance = 0.2126 * nsColor.redComponent
            + 0.7152 * nsColor.greenComponent
            + 0.0722 * nsColor.blueComponent
        return luminance > 0.68 ? Color.black.opacity(0.82) : Color.white
    }
}

// MARK: - 设置页调色板（与主题无关，保持 Apple 原生中性画布）

struct SettingsPalette {
    let isDark: Bool

    init(_ scheme: ColorScheme) {
        self.isDark = scheme == .dark
    }

    var canvasTop: Color { isDark ? Color(hex: 0x1F1F22) : Color(hex: 0xF8F8FA) }
    var canvasBottom: Color { isDark ? Color(hex: 0x141416) : Color(hex: 0xEDEEF3) }

    var cardTop: Color { isDark ? Color(hex: 0x2C2C2F) : Color.white }
    var cardBottom: Color { isDark ? Color(hex: 0x242427) : Color(hex: 0xFAFAFC) }
    var cardStroke: Color { isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.07) }
    var cardShadow: Color { isDark ? Color.black.opacity(0.38) : Color.black.opacity(0.06) }

    var divider: Color { Color.primary.opacity(isDark ? 0.10 : 0.065) }
    var fieldFill: Color { isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.042) }
    var fieldStroke: Color { isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.065) }
}

// MARK: - 渐变小图标块

struct SettingsIconTile: View {
    let symbol: String
    let gradient: [Color]
    var size: CGFloat = 30
    var symbolSize: CGFloat = 13
    var symbolColor: Color = .white
    var borderColor: Color = Color.white.opacity(0.22)
    var glowOpacity: Double = 0.26

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: size * 0.31, style: .continuous)
    }

    var body: some View {
        shape
            .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: size, height: size)
            .overlay(shape.strokeBorder(borderColor, lineWidth: 0.75))
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: symbolSize, weight: .semibold))
                    .foregroundStyle(symbolColor)
            )
            .shadow(
                color: (gradient.first ?? Color.clear).opacity(glowOpacity),
                radius: glowOpacity > 0 ? 5 : 0,
                x: 0,
                y: glowOpacity > 0 ? 2 : 0
            )
    }
}

// MARK: - 分组卡片

struct SettingsSectionCard<Content: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    let tint: Color
    private let content: Content

    @Environment(\.colorScheme) private var scheme

    init(
        symbol: String,
        title: String,
        subtitle: String = "",
        tint: Color,
        @ViewBuilder content: () -> Content
    ) {
        self.symbol = symbol
        self.title = title
        self.subtitle = subtitle
        self.tint = tint
        self.content = content()
    }

    private var palette: SettingsPalette { SettingsPalette(scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SettingsIconTile(
                    symbol: symbol,
                    gradient: [tint.opacity(0.20), tint.opacity(0.08)],
                    size: 28,
                    symbolSize: 12.5,
                    symbolColor: tint,
                    borderColor: tint.opacity(0.18),
                    glowOpacity: 0
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }

            content
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [palette.cardTop, palette.cardBottom],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .shadow(color: palette.cardShadow, radius: 12, x: 0, y: 4)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(palette.cardStroke, lineWidth: 0.75)
        )
    }
}

// MARK: - 数值胶囊

struct SettingsValueChip: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Color.primary)
            .lineLimit(1)
            .frame(minWidth: 46)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(tint.opacity(0.12)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 0.75))
    }
}

// MARK: - 强调色色板

struct SettingsAccentSwatch: View {
    let hex: String
    let name: String
    let selected: Bool
    let action: () -> Void

    @State private var hover = false

    var body: some View {
        let color = Color(hexString: hex)

        ZStack {
            Circle()
                .strokeBorder(selected ? color : Color.clear, lineWidth: 1.5)
                .frame(width: 32, height: 32)

            Circle()
                .fill(color)
                .frame(width: 25, height: 25)
                .overlay(
                    Circle().fill(
                        LinearGradient(
                            colors: [Color.white.opacity(0.30), Color.white.opacity(0.02)],
                            startPoint: .topLeading,
                            endPoint: .center
                        )
                    )
                )
                .overlay(Circle().strokeBorder(Color.white.opacity(0.26), lineWidth: 0.75))
                .shadow(color: color.opacity(selected ? 0.35 : 0.18), radius: selected ? 5 : 2, x: 0, y: 1)

            if selected {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(SettingsContrast.foreground(on: color))
                    .shadow(color: .black.opacity(0.28), radius: 1, x: 0, y: 0.5)
            }
        }
        .frame(width: 34, height: 34)
        .scaleEffect(hover ? 1.10 : 1)
        .contentShape(Circle())
        // 用 tap 手势而非 Button，避免 macOS 焦点环叠在选中圈外形成「双圈」
        .onTapGesture { action() }
        .onHover { inside in
            hover = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .animation(.easeOut(duration: 0.14), value: hover)
        .help(name)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name)
        .accessibilityValue(selected ? "已选择" : "")
        .accessibilityAction { action() }
    }
}

// MARK: - 自定义主题预设胶囊

struct SettingsPresetChip: View {
    let name: String
    let topHex: String
    let bottomHex: String
    let usesGradient: Bool
    let selected: Bool
    let accent: Color
    let action: () -> Void

    @State private var hover = false

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(
                    usesGradient
                        ? LinearGradient(
                            colors: [Color(hexString: topHex), Color(hexString: bottomHex)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        : LinearGradient(
                            colors: [Color(hexString: topHex), Color(hexString: topHex)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                )
                .frame(width: 9, height: 9)
            Text(name)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(selected ? Color.primary : .secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(selected ? accent.opacity(0.16) : Color.primary.opacity(0.06))
        )
        .overlay(
            Capsule().strokeBorder(selected ? accent.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .scaleEffect(hover ? 1.02 : 1)
        .contentShape(Capsule())
        .onTapGesture { action() }
        .onHover { inside in
            hover = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .animation(.easeOut(duration: 0.12), value: hover)
        .help("应用「\(name)」预设")
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(name)
        .accessibilityValue(selected ? "已选择" : "")
        .accessibilityAction { action() }
    }
}

// MARK: - 主题预览卡片（点击切换主题）

struct SettingsThemePreviewCard: View {
    let kind: ThemeKind
    let custom: CustomThemeConfig
    let accentHex: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false

    private static let tileSymbols = ["doc.text", "square.grid.2x2", "function", "sparkles"]

    private var isDark: Bool { scheme == .dark }
    private var accent: Color { Color(hexString: accentHex) }

    /// 统一的选中色：始终用应用强调色，避免切主题时「高亮变来变去」。
    private var identity: Color { accent }

    /// 迷你窗格图标颜色：自定义主题浅底时用强调色，深底时用白色。
    private var glyphColor: Color {
        if kind == .custom, !ThemeTokens.isLightHex(custom.topHex) {
            return .white
        }
        return accent
    }

    private var panelRadius: CGFloat {
        switch kind {
        case .flat: return 11
        case .liquid: return 18
        case .custom: return CGFloat(custom.radius)
        }
    }

    private var tileRadius: CGFloat {
        switch kind {
        case .flat: return 7
        case .liquid: return 9
        case .custom: return max(6, CGFloat(custom.radius) * 0.45)
        }
    }

    private var titleDesign: Font.Design {
        kind == .custom ? custom.font.design : .default
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            panelMock

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.displayName)
                        .font(.system(size: 12.5, weight: .semibold, design: titleDesign))
                    Text(kind.tagline)
                        .font(.system(size: 9.5, design: titleDesign))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                selectionIndicator
            }
            .padding(.horizontal, 2)
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.055) : Color.white.opacity(0.90))
                .shadow(color: Color.black.opacity(isDark ? 0.28 : 0.05), radius: 8, x: 0, y: 3)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    selected
                        ? accent
                        : Color.primary.opacity(isDark ? 0.12 : 0.08),
                    lineWidth: selected ? 2 : 1
                )
        )
        // 选中卡不再加外发光，避免和 2pt 边框一起被看成「双重高亮」
        .shadow(
            color: selected
                ? Color.clear
                : Color.black.opacity(hover ? (isDark ? 0.30 : 0.09) : 0),
            radius: hover && !selected ? 10 : 8,
            x: 0,
            y: hover && !selected ? 4 : 3
        )
        .scaleEffect(hover && !selected ? 1.01 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        // 用 tap 手势而不是 Button：macOS 的按钮焦点环会和选中边框叠成「双重高亮」
        .onTapGesture { action() }
        .onHover { inside in
            hover = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hover)
        .help("切换到\(kind.displayName)主题")
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(kind.displayName)
        .accessibilityValue(selected ? "已选择" : "")
        .accessibilityAction { action() }
    }

    // 悬浮窗迷你预览：迷你标题栏 + 2×2 模块磁贴
    private var panelMock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(glyphColor)
                    .frame(width: 6, height: 6)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.primary.opacity(0.28))
                    .frame(width: 32, height: 3)
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 16, height: 3)
            }

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6),
                ],
                spacing: 6
            ) {
                ForEach(Self.tileSymbols, id: \.self) { symbol in
                    miniTile(symbol: symbol)
                }
            }
        }
        .padding(9)
        .background(stageBackground)
        .clipShape(RoundedRectangle(cornerRadius: panelRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: panelRadius, style: .continuous)
                .strokeBorder(
                    kind == .liquid
                        ? Color.white.opacity(isDark ? 0.20 : 0.65)
                        : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)),
                    lineWidth: kind == .liquid ? 1 : 0.75
                )
        )
        .shadow(color: Color.black.opacity(isDark ? 0.30 : 0.10), radius: 7, x: 0, y: 3)
    }

    private func miniTile(symbol: String) -> some View {
        RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
            .fill(miniTileFill)
            .frame(height: 30)
            .overlay(
                RoundedRectangle(cornerRadius: tileRadius, style: .continuous)
                    .strokeBorder(miniTileStroke, lineWidth: 0.75)
            )
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(glyphColor)
            )
    }

    private var miniTileFill: AnyShapeStyle {
        switch kind {
        case .flat:
            return AnyShapeStyle(isDark ? Color.white.opacity(0.09) : Color.white.opacity(0.96))
        case .liquid:
            return AnyShapeStyle(isDark ? Color.white.opacity(0.13) : Color.white.opacity(0.56))
        case .custom:
            let lightBackground = ThemeTokens.isLightHex(custom.topHex) && ThemeTokens.isLightHex(custom.bottomHex)
            return AnyShapeStyle(lightBackground ? Color.black.opacity(0.06) : Color.white.opacity(0.14))
        }
    }

    private var miniTileStroke: Color {
        switch kind {
        case .flat:
            return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.05)
        case .liquid:
            return Color.white.opacity(isDark ? 0.18 : 0.60)
        case .custom:
            let lightBackground = ThemeTokens.isLightHex(custom.topHex) && ThemeTokens.isLightHex(custom.bottomHex)
            return lightBackground ? Color.black.opacity(0.07) : Color.white.opacity(0.16)
        }
    }

    @ViewBuilder
    private var stageBackground: some View {
        switch kind {
        case .flat:
            ZStack {
                LinearGradient(
                    colors: isDark
                        ? [Color(hex: 0x2F2F32), Color(hex: 0x26262A)]
                        : [Color(hex: 0xFFFFFF), Color(hex: 0xEFF2F7)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [accent.opacity(isDark ? 0.18 : 0.08), Color.clear],
                    center: .topTrailing,
                    startRadius: 4,
                    endRadius: 140
                )
            }
        case .liquid:
            ZStack {
                LinearGradient(
                    colors: isDark
                        ? [Color(hex: 0x2A3542), Color(hex: 0x1E2733), Color(hex: 0x2A2238)]
                        : [Color(hex: 0xEAF6FF), Color(hex: 0xDCEBFF), Color(hex: 0xEDE4FF)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color.white.opacity(isDark ? 0.14 : 0.75), Color.clear],
                    center: .init(x: 0.2, y: 0.0),
                    startRadius: 2,
                    endRadius: 150
                )
                RadialGradient(
                    colors: [Color(hex: 0x4FC3F7).opacity(isDark ? 0.24 : 0.18), Color.clear],
                    center: .bottomTrailing,
                    startRadius: 2,
                    endRadius: 150
                )
            }
        case .custom:
            ZStack {
                if custom.usesGradient {
                    LinearGradient(
                        colors: [Color(hexString: custom.topHex), Color(hexString: custom.bottomHex)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                } else {
                    Color(hexString: custom.topHex)
                }
                RadialGradient(
                    colors: [identity.opacity(isDark ? 0.18 : 0.22), Color.clear],
                    center: .topTrailing,
                    startRadius: 4,
                    endRadius: 150
                )
            }
        }
    }

    @ViewBuilder
    private var selectionIndicator: some View {
        if selected {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [accent, accent.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 20, height: 20)
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .heavy))
                    .foregroundStyle(.white)
            }
            .shadow(color: accent.opacity(0.35), radius: 4, x: 0, y: 1)
        } else {
            Circle()
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1.2)
                .frame(width: 20, height: 20)
        }
    }
}

// MARK: - 胶囊主按钮

struct SettingsPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SettingsActionPill: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(SettingsContrast.foreground(on: tint))
            .padding(.horizontal, 15)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(
                    LinearGradient(
                        colors: [tint, tint.opacity(0.82)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75))
            .shadow(color: tint.opacity(hover ? 0.38 : 0.26), radius: hover ? 10 : 7, x: 0, y: 3)
            .brightness(hover ? 0.04 : 0)
            .scaleEffect(hover ? 1.02 : 1)
        }
        .buttonStyle(SettingsPressStyle())
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - 幽灵按钮

struct SettingsGhostButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hover = false

    private var palette: SettingsPalette { SettingsPalette(scheme) }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(hover ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(palette.fieldFill.opacity(hover ? 1 : 0.6)))
            .overlay(Capsule().strokeBorder(palette.fieldStroke, lineWidth: 0.75))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: hover)
    }
}

// MARK: - 胶囊分段选择器（推理等级）

private struct SettingsReasoningOption: Identifiable {
    let id: String
    let label: String
}

struct SettingsReasoningPicker: View {
    @Binding var selection: String
    let tint: Color

    @Environment(\.colorScheme) private var scheme
    @State private var hovered: String?

    private let options: [SettingsReasoningOption] = [
        SettingsReasoningOption(id: "off", label: "关闭"),
        SettingsReasoningOption(id: "low", label: "低"),
        SettingsReasoningOption(id: "high", label: "高"),
        SettingsReasoningOption(id: "max", label: "极高"),
    ]

    private var palette: SettingsPalette { SettingsPalette(scheme) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let active = selection == option.id
                Button {
                    selection = option.id
                } label: {
                    Text(option.label)
                        .font(.system(size: 11, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? SettingsContrast.foreground(on: tint) : Color.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [tint, tint.opacity(0.82)],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    .shadow(color: tint.opacity(0.25), radius: 3, x: 0, y: 1)
                            } else if hovered == option.id {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            }
                        }
                }
                .buttonStyle(.plain)
                .onHover { inside in
                    hovered = inside ? option.id : (hovered == option.id ? nil : hovered)
                }
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(palette.fieldFill))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(palette.fieldStroke, lineWidth: 0.75)
        )
    }
}

// MARK: - 键帽

struct SettingsKeycap: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .frame(minWidth: 18)
            .padding(.horizontal, 5)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
                    .shadow(color: Color.black.opacity(0.08), radius: 0, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.75)
            )
    }
}
