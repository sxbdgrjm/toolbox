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

    func sidebarTint(_ page: SettingsView.Page) -> Color {
        switch page {
        case .general: return Color(hex: 0x64748B)
        case .home: return Color(hex: 0x2563C9)
        case .appearance: return Color(hex: 0xB53573)
        case .ai: return Color(hex: 0x7451C8)
        case .plugins: return Color(hex: 0x147A70)
        case .data: return Color(hex: 0xB45309)
        case .updates: return Color(hex: 0x0874A5)
        case .logs: return Color(hex: 0x3F58B8)
        }
    }

    func logTint(_ level: LogLevel) -> Color {
        switch level {
        case .info: return Color(hex: isDark ? 0x80C7FF : 0x135BA4)
        case .warning: return Color(hex: isDark ? 0xFFD080 : 0x8B4D00)
        case .error: return Color(hex: isDark ? 0xFF9996 : 0xAC2636)
        }
    }

    var accent: Color { Color(nsColor: .controlAccentColor) }
    var canvasTop: Color { Color(hex: isDark ? 0x121923 : 0xEFF4FA) }
    var aqua: Color { Color(hex: isDark ? 0x087579 : 0x65DCCF) }
    var sky: Color { Color(hex: isDark ? 0x156BB5 : 0x7DB8FF) }
    var iris: Color { Color(hex: isDark ? 0x594397 : 0xB7A6FF) }
    var shadow: Color { isDark ? .black : Color(hex: 0x23395C) }
    var active: Color { Color(hex: isDark ? 0x94D3FF : 0x094D99) }
    var selection: Color { Color(hex: isDark ? 0x284D72 : 0xD6EBFF) }
    var online: Color { Color(hex: isDark ? 0x49DEAC : 0x028469) }
    var offline: Color { Color(hex: isDark ? 0xFDC077 : 0xAA5D0A) }
    var cardTop: Color { isDark ? Color(hex: 0x232B38) : .white }
    var cardStroke: Color { Color.primary.opacity(isDark ? 0.11 : 0.075) }

    var divider: Color { Color.primary.opacity(isDark ? 0.10 : 0.065) }
    var fieldFill: Color { isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.042) }
    var fieldStroke: Color { isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.065) }
}

// MARK: - 设置图标

struct SettingsIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 32

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(tint.opacity(0.12), in: Circle())
            .overlay(Circle().strokeBorder(tint.opacity(0.14), lineWidth: 0.7))
            .accessibilityHidden(true)
    }
}

// MARK: - 分组卡片

struct SettingsSectionCard<Content: View>: View {
    let symbol: String
    let title: String
    let subtitle: String
    let tint: Color
    private let content: Content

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

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 11) {
                SettingsIconTile(symbol: symbol, tint: tint, size: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            content
        }
        .padding(19)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsSurface()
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
                .frame(width: 24, height: 24)
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75))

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
                .font(.system(size: 11.5, weight: .medium))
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
        case .frosted: return 18
        case .custom: return CGFloat(custom.radius)
        }
    }

    private var tileRadius: CGFloat {
        switch kind {
        case .flat: return 7
        case .frosted: return 9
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
                        .font(.system(size: 10.5, design: titleDesign))
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                        .minimumScaleFactor(0.9)
                        .fixedSize(horizontal: false, vertical: true)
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
                    kind == .frosted
                        ? Color.white.opacity(isDark ? 0.20 : 0.65)
                        : (isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)),
                    lineWidth: kind == .frosted ? 1 : 0.75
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
        case .frosted:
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
        case .frosted:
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
        case .frosted:
            ZStack {
                LinearGradient(
                    colors: isDark
                        ? [Color(hex: 0x34353B), Color(hex: 0x2A2B30), Color(hex: 0x343038)]
                        : [Color(hex: 0xF7F8FA), Color(hex: 0xEAEDF2), Color(hex: 0xF2EDF5)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                RadialGradient(
                    colors: [Color.white.opacity(isDark ? 0.12 : 0.65), Color.clear],
                    center: .init(x: 0.2, y: 0.0),
                    startRadius: 2,
                    endRadius: 150
                )
                RadialGradient(
                    colors: [accent.opacity(isDark ? 0.16 : 0.10), Color.clear],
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

struct SettingsActionPill: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                Text(title)
            }.font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 5).padding(.vertical, 2)
        }
        .modifier(SettingsButtonStyle(prominent: true))
        .controlSize(.large)
        .tint(tint).fixedSize().help(L10n.t(title))
    }
}

struct SettingsGhostButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                Text(title)
            }.font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 11).frame(height: 29)
                .settingsSurface(.control, radius: 15)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize().help(L10n.t(title))
    }
}

// MARK: - 胶囊分段选择器（推理等级）

struct SettingsReasoningPicker: View {
    let glass: Bool
    @Binding var selection: String
    private let titles = ["off": "关闭", "low": "低", "high": "高", "max": "极高"]
    var body: some View {
        ToolSegments(options: ["off", "low", "high", "max"], selection: $selection, glass: glass) { titles[$0] ?? $0 }
    }
}

/// 窗口底层只负责取景。前景文字独立绘制，不参与玻璃的自适应着色。
private struct SettingsBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.blendingMode = .behindWindow
        view.material = .underWindowBackground
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

struct SettingsCanvas: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var body: some View {
        let palette = SettingsPalette(scheme)
        ZStack {
            if opaque {
                palette.canvasTop
            } else {
                SettingsBackdrop()
                palette.canvasTop.opacity(0.52)
                GeometryReader { proxy in
                    let w = proxy.size.width, h = proxy.size.height
                    let glow = palette.isDark ? 0.38 : 0.34
                    RadialGradient(colors: [palette.aqua.opacity(glow), .clear],
                                   center: .init(x: 0.10, y: 0.04), startRadius: 0, endRadius: w * 0.54)
                    RadialGradient(colors: [palette.iris.opacity(glow), .clear],
                                   center: .init(x: 1, y: 0.12), startRadius: 0, endRadius: w * 0.52)
                    RadialGradient(colors: [palette.sky.opacity(glow), .clear],
                                   center: .init(x: 0.36, y: 1.1), startRadius: 0, endRadius: w * 0.64)
                    // 一道折光沿窗口下缘延伸，滚动时与内容保持独立。
                    Path { path in
                        path.move(to: CGPoint(x: -2, y: h * 0.64))
                        path.addCurve(to: CGPoint(x: w + 2, y: h * 0.35),
                                      control1: CGPoint(x: w * 0.54, y: h * 1.12),
                                      control2: CGPoint(x: w * 0.67, y: h * 0.43))
                        path.addLine(to: CGPoint(x: w + 2, y: h + 2))
                        path.addLine(to: CGPoint(x: -2, y: h + 2))
                        path.closeSubpath()
                    }
                    .fill(LinearGradient(colors: [palette.sky.opacity(0.12), .clear, palette.aqua.opacity(0.24)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .blur(radius: 9)
                }.clipped()
            }
        }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// 原生 Liquid Glass 用于悬浮导航与操作层，阅读区域使用稳定的半透明表面。
struct SettingsSurface: ViewModifier {
    enum Layer { case navigation, content, control }
    let layer: Layer
    let radius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast

    @ViewBuilder private func surface(_ shape: RoundedRectangle, _ palette: SettingsPalette) -> some View {
        if opaque {
            shape.fill(palette.cardTop)
        } else if layer == .content {
            shape.fill(palette.cardTop.opacity(palette.isDark ? 0.70 : 0.64))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                shape.fill(palette.cardTop.opacity(palette.isDark ? 0.24 : 0.28))
                    .glassEffect(.regular, in: shape)
            } else {
                shape.fill(.thinMaterial)
            }
            #else
            shape.fill(.thinMaterial)
            #endif
        }
    }

    func body(content: Content) -> some View {
        let palette = SettingsPalette(scheme)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let shadow = palette.isDark ? 0.19 : 0.075
        content.background {
            surface(shape, palette)
                .overlay(shape.strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(palette.isDark ? 0.22 : 0.9), palette.cardStroke,
                                            Color.white.opacity(palette.isDark ? 0.10 : 0.5)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.9))
                .shadow(color: palette.shadow.opacity(opaque ? 0 : shadow),
                        radius: layer == .navigation ? 14 : 8, y: layer == .navigation ? 6 : 3)
                .allowsHitTesting(false)
        }
        .overlay {
            if contrast == .increased || opaque {
                shape.strokeBorder(.primary.opacity(0.26), lineWidth: 1).allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func settingsSurface(_ layer: SettingsSurface.Layer = .content, radius: CGFloat = 21) -> some View {
        modifier(SettingsSurface(layer: layer, radius: radius))
    }
}

struct SettingsButtonStyle: ViewModifier {
    var prominent: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ViewBuilder func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), !opaque {
            if prominent { content.buttonStyle(.glassProminent) }
            else { content.buttonStyle(.glass) }
        } else {
            standard(content)
        }
        #else
        standard(content)
        #endif
    }

    @ViewBuilder private func standard(_ content: Content) -> some View {
        if prominent { content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule) }
        else { content.buttonStyle(.bordered).buttonBorderShape(.capsule) }
    }
}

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
