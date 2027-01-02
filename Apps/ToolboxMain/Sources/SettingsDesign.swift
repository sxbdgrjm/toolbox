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

// MARK: - 系统分组表单

struct SettingsSection<Content: View>: View {
    let title: String
    let note: String?
    private let content: Content

    init(_ title: String, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.note = note
        self.content = content()
    }

    var body: some View {
        Section {
            content.frame(maxWidth: .infinity, alignment: .leading)
        } header: {
            Text(title)
        } footer: {
            if let note {
                Text(note).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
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
        .help(L10n.t(name))
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(L10n.t(name))
        .accessibilityValue(selected ? L10n.t("已选择") : "")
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
        .help(L10n.format("应用「%@」预设", L10n.t(name)))
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(L10n.t(name))
        .accessibilityValue(selected ? L10n.t("已选择") : "")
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
        .help(L10n.format("切换到%@主题", L10n.t(kind.displayName)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(L10n.t(kind.displayName))
        .accessibilityValue(selected ? L10n.t("已选择") : "")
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

// MARK: - 系统按钮和分段控件

struct SettingsButton: View {
    let title: String
    let symbol: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) {
            Label(L10n.t(title), systemImage: symbol)
        }.fixedSize().help(L10n.t(title))
        if prominent {
            button.buttonStyle(.borderedProminent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

struct SettingsReasoningPicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("推理等级", selection: $selection) {
            Text("关闭").tag("off")
            Text("低").tag("low")
            Text("高").tag("high")
            Text("极高").tag("max")
        }
        .labelsHidden().pickerStyle(.segmented)
    }
}
