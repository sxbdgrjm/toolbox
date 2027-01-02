import AppKit
import SwiftUI

// MARK: - 卡片表面

/// 统一卡片外观：渐变填充 + hairline 描边 + 柔和阴影 + 悬停抬升。
/// 用法：`row.padding(12).cardSurface(theme)`，需要强调色发光时传 `glow:`。
struct CardSurfaceModifier: ViewModifier {
    let theme: ThemeTokens
    let radius: CGFloat
    let interactive: Bool
    let glow: Color?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let active = hovering && interactive

        content
            .background(
                shape
                    .fill(active ? theme.cardFillHover : theme.cardFill)
                    .overlay {
                        if let glow {
                            RadialGradient(
                                colors: [glow.opacity(active ? 0.20 : 0.12), glow.opacity(0)],
                                center: .topTrailing,
                                startRadius: 0,
                                endRadius: 96
                            )
                        }
                    }
                    .clipShape(shape)
            )
            .overlay(
                shape.strokeBorder(
                    active ? theme.accent.opacity(theme.hoverBorderOpacity) : theme.cardBorder,
                    lineWidth: active ? theme.cardBorderWidth + 0.5 : theme.cardBorderWidth
                )
            )
            .shadow(
                color: theme.cardShadow,
                radius: active ? theme.cardShadowRadius + 5 : theme.cardShadowRadius,
                x: 0,
                y: active ? theme.cardShadowY + 2 : theme.cardShadowY
            )
            .scaleEffect(active ? theme.hoverScale : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), value: hovering)
            .onHover { inside in
                guard interactive else { return }
                hovering = inside
                if inside {
                    NSCursor.pointingHand.set()
                } else {
                    NSCursor.arrow.set()
                }
            }
    }
}

extension View {
    func cardSurface(
        _ theme: ThemeTokens,
        radius: CGFloat? = nil,
        interactive: Bool = true,
        glow: Color? = nil
    ) -> some View {
        modifier(
            CardSurfaceModifier(
                theme: theme,
                radius: radius ?? theme.cardRadius,
                interactive: interactive,
                glow: glow
            )
        )
    }
}

// MARK: - 图标块

/// App / 模块图标块。苹果主题是「浅色底 + 彩色图标」，二次元主题是「渐变贴纸」。
struct IconTile: View {
    let symbol: String
    let tint: Color
    let theme: ThemeTokens
    var size: CGFloat = 32
    var forceStyle: TileStyle?

    private var style: TileStyle { forceStyle ?? theme.tileStyle }
    private var radius: CGFloat { size * (theme.tileCornerRatio) }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    var body: some View {
        ZStack {
            switch style {
            case .soft:
                shape.fill(
                    LinearGradient(
                        colors: [tint.opacity(0.22), tint.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                shape.strokeBorder(tint.opacity(0.16), lineWidth: 0.5)
                glyph(color: tint)
            case .solid:
                shape.fill(tint.gradient)
                shape.fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.34),
                            Color.white.opacity(0.04),
                            Color.black.opacity(0.07),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6)
                glyph(color: .white)
            }
        }
        .frame(width: size, height: size)
        .shadow(
            color: style == .solid ? tint.opacity(0.32) : Color.clear,
            radius: 0,
            x: 0,
            y: 2
        )
    }

    private func glyph(color: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(color)
            .shadow(
                color: style == .solid ? Color.black.opacity(0.16) : Color.clear,
                radius: 0.5,
                x: 0,
                y: 0.5
            )
    }
}

// MARK: - 圆形图标按钮

/// 头部 / 工具条上使用的圆形图标按钮，带悬停底色与可选中态。
struct IconActionButton: View {
    let symbol: String
    let theme: ThemeTokens
    var active: Bool = false
    var size: CGFloat = 26
    var help: String?
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.44, weight: .semibold))
                .foregroundStyle(active ? Color.white : theme.secondaryText)
                .frame(width: size, height: size)
                .background(
                    Circle().fill(
                        active
                            ? AnyShapeStyle(theme.accentFill)
                            : AnyShapeStyle(hovering ? theme.accent.opacity(0.14) : theme.chipBackground)
                    )
                )
                .overlay(
                    Circle().strokeBorder(
                        hovering && !active ? theme.accent.opacity(0.20) : Color.clear,
                        lineWidth: 0.6
                    )
                )
                .shadow(
                    color: active ? theme.accentShadow : Color.clear,
                    radius: active ? 5 : 0,
                    x: 0,
                    y: active ? 2 : 0
                )
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .help(L10n.t(help ?? ""))
    }
}

// MARK: - 胶囊按钮

struct PillButton: View {
    let title: String
    let theme: ThemeTokens
    var systemImage: String?
    var prominent: Bool = false
    var enabled: Bool = true
    var help: String?
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 9.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: theme.fontDesign))
            }
            .foregroundStyle(prominent ? Color.white : theme.primaryText.opacity(hovering ? 1 : 0.88))
            .padding(.horizontal, 10)
            .padding(.vertical, 5.5)
            .background(
                Group {
                    if prominent {
                        Capsule()
                            .fill(theme.accentFill)
                            .shadow(
                                color: theme.accentShadow,
                                radius: hovering ? 7 : 3,
                                x: 0,
                                y: hovering ? 3 : 2
                            )
                    } else {
                        Capsule()
                            .fill(hovering ? theme.accent.opacity(0.16) : theme.chipBackground)
                            .overlay(
                                Capsule().strokeBorder(
                                    hovering ? theme.accent.opacity(0.22) : Color.clear,
                                    lineWidth: 0.6
                                )
                            )
                    }
                }
            )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.42)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .onHover { inside in
            guard enabled else { return }
            hovering = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .help(L10n.t(help ?? ""))
    }
}

// MARK: - 小构件

/// 键帽（底部快捷键提示）。
struct KeyCap: View {
    let text: String
    let theme: ThemeTokens

    var body: some View {
        Text(text)
            .font(.system(size: 9.5, weight: .medium, design: .rounded))
            .foregroundStyle(theme.tertiaryText)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(theme.chipBackground.opacity(0.75))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(theme.cardBorder, lineWidth: 0.5)
            )
    }
}

/// 状态圆点。
struct StatusDot: View {
    let color: Color
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .overlay(
                Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 0.5)
            )
            .shadow(color: color.opacity(0.55), radius: 2.5, x: 0, y: 0)
    }
}

/// 小节标题（模块详情页 / 设置卡片内部使用）。
struct SectionHeader: View {
    let title: String
    let theme: ThemeTokens
    var systemImage: String?

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(theme.accent)
            }
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: theme.fontDesign))
                .foregroundStyle(theme.secondaryText)
                .tracking(0.4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 小标签（v1.1、已配置、3 条 等）。
struct TagChip: View {
    let text: String
    let theme: ThemeTokens
    var tint: Color?
    /// 用户自定义标签（如快捷方式分组）原样显示，不参与 UI 文案翻译。
    var verbatim: Bool = false

    var body: some View {
        let color = tint ?? theme.accent
        let label = verbatim ? Text(verbatim: text) : Text(text)
        label
            .font(.system(size: 9.5, weight: .semibold, design: theme.fontDesign))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(color.opacity(0.13)))
            .overlay(Capsule().strokeBorder(color.opacity(0.16), lineWidth: 0.5))
    }
}

/// 细分割线。
struct HairlineDivider: View {
    let theme: ThemeTokens

    var body: some View {
        Rectangle()
            .fill(theme.divider)
            .frame(height: 0.5)
    }
}

/// 统一分段选择。与面板共用字体和强调色，保留键盘焦点与降低动态效果选项。
struct ToolSegments<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var theme: ThemeTokens? = nil
    var glass = true
    let label: (Option) -> String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @Namespace private var track
    @FocusState private var focus: Option?

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.system(size: 12, weight: selected ? .semibold : .medium,
                                      design: theme?.fontDesign ?? .default))
                        .lineLimit(1).minimumScaleFactor(0.76)
                        .foregroundStyle(selected ? (theme?.primaryText ?? .primary) : (theme?.secondaryText ?? .secondary))
                        .frame(maxWidth: .infinity).frame(height: 25)
                        .background {
                            if selected { thumb.matchedGeometryEffect(id: "selected", in: track) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focused($focus, equals: option)
                .focusEffectDisabled()
                .overlay(Capsule().stroke(focus == option ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(3)
        .background((theme?.primaryText ?? Color.primary).opacity(0.065), in: Capsule())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.17), value: selection)
    }

    @ViewBuilder private var thumb: some View {
        let translucent = glass && !reduceTransparency && (theme == nil || theme?.kind == .frosted)
        #if compiler(>=6.2)
        if #available(macOS 26.0, *), translucent {
            fallback(true).glassEffect(.regular, in: Capsule())
        } else { fallback(translucent) }
        #else
        fallback(translucent)
        #endif
    }

    private func fallback(_ translucent: Bool) -> some View {
        let dark = theme.map { ThemeTokens.isLight($0.primaryText) } ?? (scheme == .dark)
        return Capsule()
            .fill((dark ? Color.white.opacity(0.16) : Color.white).opacity(translucent ? 0.84 : 1))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.11), radius: 2, y: 1)
    }
}
