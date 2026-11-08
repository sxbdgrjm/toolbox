import AppKit
import SwiftUI

// MARK: - 日志

enum DemoLog {
    private static let url = URL(fileURLWithPath: "/tmp/liquid-glass-demo.log")

    static func log(_ text: String) {
        let line = "[\(Date())] \(text)\n"
        guard let data = line.data(using: .utf8) else { return }
        if FileManager.default.fileExists(atPath: url.path),
           let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}

// MARK: - 状态

enum GlassMode {
    case liquid
    case frosted
}

enum GlassStyleIndex: Int, CaseIterable {
    case regular
    case clear

    var title: String {
        switch self {
        case .regular: return "Regular（常规）"
        case .clear: return "Clear（更透）"
        }
    }
}

struct DemoTint: Equatable {
    let name: String
    let color: NSColor?
}

// MARK: - SwiftUI 内容

struct DemoRootView: View {
    let systemVersion: String
    let glassAvailable: Bool
    let mode: GlassMode
    let styleTitle: String
    let tintName: String
    let veilTitle: String
    let veilOpacity: Double
    let onToggleMode: () -> Void
    let onCycleStyle: () -> Void
    let onCycleTint: () -> Void
    let onCycleVeil: () -> Void
    let onQuit: () -> Void

    var body: some View {
        ZStack {
            if veilOpacity > 0 {
                Color.white.opacity(veilOpacity)
                    .ignoresSafeArea()
            }

            VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "drop.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 1) {
                    Text("液态玻璃 Demo")
                        .font(.system(size: 17, weight: .bold))
                    Text("这扇小窗整个背景就是系统玻璃，可直接对比两种材质")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button(action: onQuit) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }

            Divider().opacity(0.4)

            Text(statusText)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button(action: onToggleMode) {
                    Label(mode == .liquid ? "切成毛玻璃" : "切成真玻璃", systemImage: "square.on.square")
                }
                .buttonStyle(.borderedProminent)

                Button(action: onCycleStyle) {
                    Label("样式：\(styleTitle)", systemImage: "circle.lefthalf.filled")
                }
                .buttonStyle(.bordered)
                .disabled(!glassAvailable || mode == .frosted)

                Button(action: onCycleTint) {
                    Label("Tint：\(tintName)", systemImage: "paintpalette")
                }
                .buttonStyle(.bordered)
                .disabled(mode == .frosted)

                Button(action: onCycleVeil) {
                    Label("浓度：\(veilTitle)", systemImage: "circle.dotted")
                }
                .buttonStyle(.bordered)
                .disabled(mode == .frosted)

                Spacer(minLength: 0)
            }
            .controlSize(.small)

            Text("拖动窗口：按住窗口空白处拖动（或点按钮换位置）")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
            }
            .padding(18)
            .frame(width: 440, height: 240)
        }
        .frame(width: 440, height: 240)
    }

    private var statusText: String {
        var lines: [String] = []
        lines.append("系统：\(systemVersion)")
        lines.append(glassAvailable ? "NSGlassEffectView：可用（macOS 26+）" : "NSGlassEffectView：不可用（降级毛玻璃）")
        if mode == .liquid {
            lines.append("当前材质：真·液态玻璃 · \(styleTitle) · Tint \(tintName) · 白雾 \(veilTitle)")
        } else {
            lines.append("当前材质：毛玻璃 NSVisualEffectView(.hudWindow)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 窗口

final class DemoWindow: NSWindow {
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            // 只在空白处拖动（避免抢按钮点击）：记录起点
            dragOrigin = frame.origin
            dragMouse = NSEvent.mouseLocation
        } else if event.type == .leftMouseDragged, let origin = dragOrigin, let mouse = dragMouse {
            let current = NSEvent.mouseLocation
            setFrameOrigin(NSPoint(
                x: origin.x + (current.x - mouse.x),
                y: origin.y + (current.y - mouse.y)
            ))
            return
        } else if event.type == .leftMouseUp {
            dragOrigin = nil
            dragMouse = nil
        }
        super.sendEvent(event)
    }

    private var dragOrigin: NSPoint?
    private var dragMouse: NSPoint?
}

@MainActor
final class DemoAppDelegate: NSObject, NSApplicationDelegate {
    private var window: DemoWindow!
    private var mode: GlassMode = .liquid
    private var styleIndex: GlassStyleIndex = .clear
    private var tintIndex = 0
    private var veilIndex = 2
    private let veils: [Double] = [0, 0.06, 0.10, 0.14, 0.20]

    private let size = NSSize(width: 440, height: 240)
    private let tints: [DemoTint] = [
        .init(name: "无", color: nil),
        .init(name: "白色", color: NSColor.white.withAlphaComponent(0.16)),
        .init(name: "蓝色", color: NSColor.systemBlue.withAlphaComponent(0.22)),
        .init(name: "粉色", color: NSColor.systemPink.withAlphaComponent(0.22)),
    ]

    private var glassAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let version = ProcessInfo.processInfo.operatingSystemVersionString
        DemoLog.log("launch os=\(version) glassAvailable=\(glassAvailable)")

        window = DemoWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.animationBehavior = .none

        installContent()
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // MARK: 内容

    private func installContent() {
        let root = DemoRootView(
            systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
            glassAvailable: glassAvailable,
            mode: mode,
            styleTitle: styleIndex.title,
            tintName: tints[tintIndex].name,
            veilTitle: veilTitle,
            veilOpacity: mode == .liquid ? veils[veilIndex] : 0,
            onToggleMode: { [weak self] in self?.toggleMode() },
            onCycleStyle: { [weak self] in self?.cycleStyle() },
            onCycleTint: { [weak self] in self?.cycleTint() },
            onCycleVeil: { [weak self] in self?.cycleVeil() },
            onQuit: { NSApp.terminate(nil) }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        if mode == .liquid, glassAvailable {
            if #available(macOS 26.0, *) {
                let glass = NSGlassEffectView()
                glass.style = styleIndex == .regular ? .regular : .clear
                glass.cornerRadius = 28
                glass.tintColor = tints[tintIndex].color
                glass.frame = NSRect(origin: .zero, size: size)
                glass.autoresizingMask = [.width, .height]
                glass.contentView = hosting
                window.contentView = glass
                DemoLog.log("content=NSGlassEffectView style=\(styleIndex.title) tint=\(tints[tintIndex].name) veil=\(veilTitle)")
                return
            }
        }

        // 毛玻璃 / 低版本兜底
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.wantsLayer = true
        effect.layer?.cornerRadius = 28
        effect.layer?.masksToBounds = true
        effect.autoresizingMask = [.width, .height]
        hosting.frame = effect.bounds
        effect.addSubview(hosting)
        window.contentView = effect
        DemoLog.log("content=NSVisualEffectView material=hudWindow (fallback)")
    }

    private func toggleMode() {
        mode = mode == .liquid ? .frosted : .liquid
        installContent()
    }

    private func cycleStyle() {
        guard mode == .liquid, glassAvailable else { return }
        let all = GlassStyleIndex.allCases
        let next = (all.firstIndex(of: styleIndex) ?? 0) + 1
        styleIndex = all[next % all.count]
        installContent()
    }

    private func cycleTint() {
        tintIndex = (tintIndex + 1) % tints.count
        installContent()
    }

    private var veilTitle: String {
        veils[veilIndex] == 0 ? "无" : "\(Int(veils[veilIndex] * 100))%"
    }

    private func cycleVeil() {
        veilIndex = (veilIndex + 1) % veils.count
        installContent()
    }
}

// MARK: - 启动

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { DemoAppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.regular)

let mainMenu = NSMenu()
let appMenuItem = NSMenuItem()
let appMenu = NSMenu()
appMenu.addItem(withTitle: "退出 Demo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
appMenuItem.submenu = appMenu
mainMenu.addItem(appMenuItem)
app.mainMenu = mainMenu

app.run()
