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

/// 图形按 100 × 100 单位设计。小尺寸省略细描边，保留提手、上下箱体及锁扣。
func iconView(size: CGFloat) -> some View {
    let side = size * 0.805
    let u = side / 100
    let shell = RoundedRectangle(cornerRadius: 23 * u, style: .continuous)
    let box = RoundedRectangle(cornerRadius: 10 * u, style: .continuous)
    let handle = RoundedRectangle(cornerRadius: 7 * u, style: .continuous)
    let buckle = RoundedRectangle(cornerRadius: 3 * u, style: .continuous)
    let graphite = Color(hex: 0x122A30)
    let pearl = Color(hex: 0xF1FFF9)

    return ZStack {
        shell.fill(LinearGradient(colors: [Color(hex: 0x38565B), graphite, Color(hex: 0x091B21)],
                                  startPoint: .topLeading, endPoint: .bottomTrailing))
        shell.strokeBorder(Color.white.opacity(0.18), lineWidth: size > 48 ? 0.65 * u : 0)
        handle.strokeBorder(LinearGradient(colors: [pearl, Color(hex: 0x92B6B4)],
                                           startPoint: .top, endPoint: .bottom), lineWidth: 5.8 * u)
            .frame(width: 33 * u, height: 23 * u).offset(y: -18 * u)
        ZStack {
            box.fill(LinearGradient(colors: [Color(hex: 0x52EBD0), Color(hex: 0x0CADA3)],
                                    startPoint: .top, endPoint: .bottom))
            VStack(spacing: 0) {
                LinearGradient(colors: [Color(hex: 0xB4FFEA), Color(hex: 0x60EACF)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .frame(height: 19 * u)
                graphite.frame(height: 4.5 * u)
                Spacer(minLength: 0)
            }.clipShape(box)
            if size > 48 {
                box.strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .clear, .white.opacity(0.24)],
                                                startPoint: .top, endPoint: .bottom), lineWidth: 0.9 * u)
            }
            buckle.fill(graphite).frame(width: 17 * u, height: 19 * u).offset(y: -2 * u)
            buckle.fill(LinearGradient(colors: [.white, pearl, Color(hex: 0xBCDCD9)],
                                       startPoint: .top, endPoint: .bottom))
                .frame(width: 11 * u, height: 13 * u).offset(y: -2 * u)
        }
        .frame(width: 68 * u, height: 47 * u)
        .shadow(color: .black.opacity(0.28), radius: 3 * u, y: 3 * u)
        .offset(y: 7 * u)
    }
    .frame(width: side, height: side)
    .shadow(color: .black.opacity(0.26), radius: size * 0.026, y: size * 0.015)
    .frame(width: size, height: size)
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

    let iconset = outDir + "/AppIcon.iconset"
    try! FileManager.default.createDirectory(atPath: iconset, withIntermediateDirectories: true)
    for base in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let side = CGFloat(base * scale)
            let suffix = scale == 2 ? "@2x" : ""
            render(iconView(size: side), width: side, height: side,
                   path: "\(iconset)/icon_\(base)x\(base)\(suffix).png")
        }
    }
    render(iconView(size: 1024), width: 1024, height: 1024, path: "\(outDir)/icon-1024.png")

    let cover = ZStack {
        LinearGradient(
            colors: [Color(hex: 0x102027), Color(hex: 0x254348)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        HStack(spacing: 110) {
            iconView(size: 520)
                .shadow(color: Color(hex: 0x36D9BE).opacity(0.35), radius: 60, y: 20)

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
