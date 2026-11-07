import AppKit
import AVFoundation
import SwiftUI

// MARK: - 弹窗视图

struct AlarmPopupConfiguration {
    var title: String
    var content: String
    var background: AlarmBackground
    var mainImagePath: String?
    var accentHex: String = "F0568C"
}

struct AlarmPopupView: View {
    let config: AlarmPopupConfiguration
    let onClose: () -> Void

    private var backgroundImage: NSImage? {
        guard config.background.kind == .image,
              let path = config.background.imagePath,
              let image = NSImage(contentsOfFile: path)
        else { return nil }
        return image
    }

    private var mainImage: NSImage? {
        guard let path = config.mainImagePath,
              let image = NSImage(contentsOfFile: path)
        else { return nil }
        return image
    }

    private var isLightBackground: Bool {
        switch config.background.kind {
        case .image:
            return false
        case .solid:
            return ThemeTokens.isLightHex(config.background.topHex)
        case .gradient:
            return ThemeTokens.isLightHex(config.background.topHex)
                && ThemeTokens.isLightHex(config.background.bottomHex)
        }
    }

    private var primaryText: Color {
        isLightBackground ? Color(hex: 0x1D1D1F) : .white
    }

    private var secondaryText: Color {
        isLightBackground ? Color(hex: 0x1D1D1F).opacity(0.68) : Color.white.opacity(0.82)
    }

    var body: some View {
        ZStack {
            backdrop

            HStack(alignment: .center, spacing: 13) {
                mainImageView

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .top, spacing: 8) {
                        Text(config.title)
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        closeButton
                    }

                    if !config.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(config.content)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                            .lineSpacing(2)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(16)
        }
        .frame(width: 368, height: 168)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(
                    isLightBackground ? Color.black.opacity(0.08) : Color.white.opacity(0.30),
                    lineWidth: 0.8
                )
        )
    }

    private var backdrop: some View {
        ZStack {
            switch config.background.kind {
            case .gradient:
                LinearGradient(
                    colors: [
                        Color(alarmHex: config.background.topHex),
                        Color(alarmHex: config.background.bottomHex),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .solid:
                Color(alarmHex: config.background.topHex)
            case .image:
                if let image = backgroundImage {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .overlay(Color.black.opacity(0.32))
                } else {
                    LinearGradient(
                        colors: [
                            Color(alarmHex: config.background.topHex),
                            Color(alarmHex: config.background.bottomHex),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }

            // 顶部一点柔光，避免整块颜色太平
            LinearGradient(
                colors: [Color.white.opacity(0.18), Color.clear],
                startPoint: .top,
                endPoint: .center
            )
        }
    }

    private var mainImageView: some View {
        Group {
            if let image = mainImage {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isLightBackground ? Color.white.opacity(0.55) : Color.white.opacity(0.16))
                    Image(systemName: "alarm.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(isLightBackground ? Color(alarmHex: config.accentHex) : .white)
                }
            }
        }
        .frame(width: 64, height: 64)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.75)
        )
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(primaryText.opacity(0.75))
                .frame(width: 20, height: 20)
                .background(
                    Circle().fill(
                        isLightBackground ? Color.black.opacity(0.08) : Color.white.opacity(0.18)
                    )
                )
        }
        .buttonStyle(.plain)
        .help("关闭")
    }
}

// MARK: - 提示音

final class AlarmSoundPlayer {
    private var player: AVAudioPlayer?
    private var periodicTimer: Timer?
    private var systemSound: NSSound?

    /// 自定义音频优先；否则用预设系统音；最后兜底 Glass。
    private func resolvedPath(for alarm: Alarm) -> String? {
        if let path = alarm.soundPath, FileManager.default.fileExists(atPath: path) {
            return path
        }
        if let preset = alarm.soundPreset {
            let path = "/System/Library/Sounds/\(preset).aiff"
            if FileManager.default.fileExists(atPath: path) { return path }
        }
        let fallback = "/System/Library/Sounds/Glass.aiff"
        return FileManager.default.fileExists(atPath: fallback) ? fallback : nil
    }

    func start(for alarm: Alarm) {
        stop()

        if let path = resolvedPath(for: alarm),
           let audio = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path)) {
            player = audio
            audio.prepareToPlay()
            switch alarm.soundMode {
            case .once:
                audio.play()
            case .loop:
                audio.numberOfLoops = -1
                audio.play()
            case .periodic:
                audio.play()
                let interval = TimeInterval(max(alarm.periodicInterval, 1))
                periodicTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak audio] _ in
                    guard let audio else { return }
                    audio.currentTime = 0
                    audio.play()
                }
                if let timer = periodicTimer {
                    RunLoop.main.add(timer, forMode: .common)
                }
            }
            return
        }

        // 没有自定义音频时用系统音兜底
        let sound = NSSound(named: NSSound.Name("Glass")) ?? NSSound(named: NSSound.Name("Ping"))
        systemSound = sound
        switch alarm.soundMode {
        case .once:
            sound?.play()
        case .loop:
            sound?.loops = true
            sound?.play()
        case .periodic:
            sound?.play()
            let interval = TimeInterval(max(alarm.periodicInterval, 1))
            periodicTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak sound] _ in
                sound?.play()
            }
            if let timer = periodicTimer {
                RunLoop.main.add(timer, forMode: .common)
            }
        }
    }

    func stop() {
        periodicTimer?.invalidate()
        periodicTimer = nil
        player?.stop()
        player = nil
        systemSound?.stop()
        systemSound = nil
    }
}

// MARK: - 弹窗窗口

@MainActor
final class AlarmPopupController {
    static let shared = AlarmPopupController()

    private var window: NSPanel?
    private var dismissTimer: Timer?
    private var closing = false
    private let soundPlayer = AlarmSoundPlayer()

    private var slideTimer: Timer?
    private var slideFrom: NSPoint = .zero
    private var slideTo: NSPoint = .zero
    private var slideStartedAt: Date?
    private var slideDuration: TimeInterval = 0.3
    private var slideCompletion: (() -> Void)?

    var isShowing: Bool { window != nil }
    var onDismissed: (() -> Void)?

    func show(_ alarm: Alarm) {
        close(animated: false, notify: false)
        stopSlide()
        closing = false

        // 先出声再建窗口：避免 SwiftUI 首次渲染拖慢「试响」
        soundPlayer.start(for: alarm)

        let config = AlarmPopupConfiguration(
            title: alarm.title,
            content: alarm.content,
            background: alarm.background,
            mainImagePath: alarm.mainImagePath
        )

        let size = NSSize(width: 368, height: 168)
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let screenFrame = screen?.frame ?? visible

        let target = NSPoint(
            x: visible.maxX - size.width - 18,
            y: visible.maxY - size.height - 18
        )
        let start = NSPoint(x: screenFrame.maxX + 24, y: target.y)

        let panel = NSPanel(
            contentRect: NSRect(origin: start, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        // 高于悬浮面板（statusBar=25），避免弹窗被面板挡住
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.animationBehavior = .none

        let hosting = NSHostingView(
            rootView: AlarmPopupView(config: config) { [weak self] in
                self?.close()
            }
        )
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setFrameOrigin(start)
        panel.orderFrontRegardless()

        window = panel
        AlarmDebug.log("show title=\(alarm.title) screen=\(screenFrame) target=\(target) level=\(panel.level.rawValue)")

        // NSWindow.animationBehavior == .none 会让 animator() 动画失效，这里改用手动逐帧滑动
        animateWindow(panel, to: target, duration: 0.30) {
            AlarmDebug.log("frame=\(panel.frame) visible=\(panel.isVisible) alpha=\(panel.alphaValue) occlusion=\(panel.occlusionState.rawValue) level=\(panel.level.rawValue)")
        }

        // 调试：把真实弹窗窗口内容截一张图（仅 --alarm-debug 时）
        if CommandLine.arguments.contains("--alarm-debug") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak panel] in
                guard let panel, let view = panel.contentView,
                      let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            if let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: URL(fileURLWithPath: "/tmp/toolbox-alarm-popup.png"))
                AlarmDebug.log("snapshot written \(rep.pixelsWide)x\(rep.pixelsHigh)")
                }
            }
        }

        // 弹窗自动收起的计时与提示音完全独立：
        // 提示音按自己的循环/周期节奏播放；这里到点收起弹窗时再停止提示音。
        scheduleAutoDismiss(seconds: alarm.popupDuration)
    }

    func close(animated: Bool = true, notify: Bool = true) {
        guard let panel = window, !closing else { return }
        closing = true
        dismissTimer?.invalidate()
        dismissTimer = nil
        soundPlayer.stop()

        let finish: () -> Void = { [weak self] in
            guard let self else { return }
            self.stopSlide()
            self.window?.orderOut(nil)
            self.window = nil
            self.closing = false
            AlarmDebug.log("closed notify=\(notify)")
            if notify {
                self.onDismissed?()
            }
        }

        if animated {
            let screen = panel.screen ?? NSScreen.main
            let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let out = NSPoint(x: screenFrame.maxX + 24, y: panel.frame.origin.y)
            animateWindow(panel, to: out, duration: 0.22) {
                finish()
            }
        } else {
            finish()
        }
    }

    private func animateWindow(_ panel: NSPanel, to target: NSPoint, duration: TimeInterval, completion: (() -> Void)? = nil) {
        slideTimer?.invalidate()
        slideFrom = panel.frame.origin
        slideTo = target
        slideStartedAt = Date()
        slideDuration = max(duration, 0.01)
        slideCompletion = completion

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self, weak panel] _ in
            guard let self, let panel else { return }
            self.tickSlide(panel)
        }
        RunLoop.main.add(timer, forMode: .common)
        slideTimer = timer
        tickSlide(panel)
    }

    private func tickSlide(_ panel: NSPanel) {
        guard let startedAt = slideStartedAt else { return }
        let raw = min(max(Date().timeIntervalSince(startedAt) / slideDuration, 0), 1)
        let eased = 1 - pow(1 - raw, 3)
        let x = slideFrom.x + (slideTo.x - slideFrom.x) * eased
        let y = slideFrom.y + (slideTo.y - slideFrom.y) * eased
        panel.setFrameOrigin(NSPoint(x: x, y: y))

        if raw >= 1 {
            slideTimer?.invalidate()
            slideTimer = nil
            slideStartedAt = nil
            let completion = slideCompletion
            slideCompletion = nil
            completion?()
        }
    }

    private func stopSlide() {
        slideTimer?.invalidate()
        slideTimer = nil
        slideStartedAt = nil
        slideCompletion = nil
    }

    private func scheduleAutoDismiss(seconds: Int) {
        AlarmDebug.log("auto-dismiss in \(seconds)s")
        dismissTimer?.invalidate()
        let duration = TimeInterval(min(max(seconds, 3), 600))
        dismissTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            Task { @MainActor in
                self?.close()
            }
        }
        if let timer = dismissTimer {
            RunLoop.main.add(timer, forMode: .common)
        }
    }
}


// MARK: - 调试日志

enum AlarmDebug {
    private static let url = URL(fileURLWithPath: "/tmp/toolbox-alarm.log")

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
