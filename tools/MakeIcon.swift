import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// macOS 应用图标：824×824 的圆角方块居中放在 1024 画布里，
/// 粉色→紫色渐变 + 顶部柔光 + 白色键帽式 2×2 网格。
func iconView(size: CGFloat) -> some View {
    let squircle = size * 0.805
    let corner = squircle * 0.225
    let tile = squircle * 0.19
    let gap = squircle * 0.045
    let tileCorner = tile * 0.20

    return ZStack {
        ZStack {
            // 底：渐变
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(hex: 0xFFA6C9),
                            Color(hex: 0xF0568C),
                            Color(hex: 0x9D6BFF),
                            Color(hex: 0x7C4DFF),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // 顶部柔光
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    RadialGradient(
                        colors: [Color.white.opacity(0.42), Color.white.opacity(0.0)],
                        center: .init(x: 0.32, y: 0.14),
                        startRadius: 0,
                        endRadius: squircle * 0.85
                    )
                )

            // 底部压暗，做出体积
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.clear, Color(hex: 0x3B1B60, opacity: 0.28)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                )

            // 内侧高光描边
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(0.42), lineWidth: squircle * 0.008)

            // 2×2 键帽
            VStack(spacing: gap) {
                HStack(spacing: gap) {
                    tileView(tile, corner: tileCorner)
                    tileView(tile, corner: tileCorner)
                }
                HStack(spacing: gap) {
                    tileView(tile, corner: tileCorner)
                    tileView(tile, corner: tileCorner)
                }
            }

            // 右上角小星星
            Image(systemName: "sparkle")
                .font(.system(size: squircle * 0.075, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.85))
                .offset(x: squircle * 0.318, y: -squircle * 0.30)
        }
        .frame(width: squircle, height: squircle)
        .shadow(color: Color(hex: 0x5B2A7A, opacity: 0.35), radius: size * 0.026, x: 0, y: size * 0.014)
    }
    .frame(width: size, height: size)
}

func tileView(_ size: CGFloat, corner: CGFloat) -> some View {
    ZStack {
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.white, Color(hex: 0xF6F0FF)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(Color.white.opacity(0.85), lineWidth: size * 0.012)
        // 顶部一点内高光
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.9), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .center
                )
            )
    }
    .frame(width: size, height: size)
    .shadow(color: Color(hex: 0x6B2E8E, opacity: 0.30), radius: size * 0.10, x: 0, y: size * 0.06)
}

@MainActor
func render<V: View>(_ view: V, width: CGFloat, height: CGFloat, path: String) {
    let renderer = ImageRenderer(content: view.frame(width: width, height: height))
    renderer.scale = 1
    guard
        let image = renderer.nsImage,
        let tiff = image.tiffRepresentation,
        let rep = NSBitmapImageRep(data: tiff),
        let png = rep.representation(using: .png, properties: [:])
    else {
        print("render failed: \(path)")
        return
    }
    try? png.write(to: URL(fileURLWithPath: path))
    print("wrote \(path)")
}

MainActor.assumeIsolated {
    _ = NSApplication.shared
    let outDir = CommandLine.arguments.dropFirst().first ?? "."

    render(iconView(size: 1024), width: 1024, height: 1024, path: "\(outDir)/icon-1024.png")

    let cover = ZStack {
        LinearGradient(
            colors: [Color(hex: 0x14131A), Color(hex: 0x2A1E35)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        HStack(spacing: 110) {
            iconView(size: 520)
                .shadow(color: Color(hex: 0xFF5C8A).opacity(0.35), radius: 60, y: 20)

            VStack(alignment: .leading, spacing: 22) {
                Text("工具箱")
                    .font(.system(size: 118, weight: .bold))
                    .foregroundStyle(.white)

                Text("Mac 模块化悬浮工具箱")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))

                Text("文本模板 · 快速启动 · 计算器 · AI 助手")
                    .font(.system(size: 26))
                    .foregroundStyle(.white.opacity(0.42))
            }
        }
    }

    render(cover, width: 1600, height: 1000, path: "\(outDir)/cover.png")
}
