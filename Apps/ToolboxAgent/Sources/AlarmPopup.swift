import AppKit
import AVFoundation
import ImageIO
import SwiftUI

// MARK: - 图片解码 / 缩略图缓存

/// 编辑器与弹窗共用：后台解码、下采样并缓存闹钟图片。
/// 限制文件字节数、源图像素、输出缩略图像素；缓存 key 包含路径 + 修改时间 + 文件大小 + 目标像素。
final class AlarmImageLoader {
    static let shared = AlarmImageLoader()

    static let maxSourceDimension = 12_000
    static let maxSourcePixelCount = 60_000_000

    private let cache = NSCache<NSString, NSImage>()
    private let workQueue = DispatchQueue(
        label: "local.toolbox.alarm-image",
        qos: .utility,
        attributes: .concurrent
    )

    private init() {
        cache.countLimit = 48
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    private struct FileStamp {
        var modifiedAt: TimeInterval
        var size: Int64
    }

    private func stamp(for path: String) -> FileStamp? {
        let url = URL(fileURLWithPath: path)
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate,
              let size = values.fileSize
        else { return nil }
        return FileStamp(modifiedAt: modified.timeIntervalSince1970, size: Int64(size))
    }

    private func cacheKey(path: String, maxPixel: Int, stamp: FileStamp) -> String {
        "\(path)|\(stamp.modifiedAt)|\(stamp.size)|\(maxPixel)"
    }

    /// 仅同步读取已解码好的缩略图（用于视图初始化时避免占位闪烁）；未命中返回 nil。
    func cachedImage(path: String?, maxPixel: Int) -> NSImage? {
        guard let path = AlarmMediaPolicy.sanitizedPath(path, kind: .image),
              let stamp = stamp(for: path)
        else { return nil }
        return cache.object(forKey: cacheKey(path: path, maxPixel: maxPixel, stamp: stamp) as NSString)
    }

    /// 异步加载并以 `maxPixel` 为最长边下采样；不阻塞主线程。
    func load(path: String?, maxPixel: Int) async -> NSImage? {
        guard let path = AlarmMediaPolicy.sanitizedPath(path, kind: .image),
              let stamp = stamp(for: path)
        else { return nil }
        let key = cacheKey(path: path, maxPixel: maxPixel, stamp: stamp)
        if let cached = cache.object(forKey: key as NSString) { return cached }
        return await withCheckedContinuation { continuation in
            workQueue.async { [weak self] in
                let image = Self.decode(path: path, maxPixel: maxPixel)
                if let image, let self {
                    self.cache.setObject(image, forKey: key as NSString, cost: Self.cost(of: image))
                }
                continuation.resume(returning: image)
            }
        }
    }

    private static func cost(of image: NSImage) -> Int {
        let width = Int(max(image.size.width, 1))
        let height = Int(max(image.size.height, 1))
        return width * height * 4
    }

    private static func decode(path: String, maxPixel: Int) -> NSImage? {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let size = values.fileSize,
              Int64(size) <= AlarmMediaPolicy.maxImageBytes
        else { return nil }

        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0,
              width <= maxSourceDimension, height <= maxSourceDimension,
              width * height <= maxSourcePixelCount
        else { return nil }

        let pixelSize = max(16, min(maxPixel, 2048))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        guard cgImage.width <= pixelSize, cgImage.height <= pixelSize else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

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
    /// 「稍后提醒」回调（分钟数）；为空时按钮仅展示、不响应（自检 / 预览用）。
    var onSnooze: ((Int) -> Void)? = nil

    @State private var backgroundImage: NSImage?
    @State private var mainImage: NSImage?

    init(
        config: AlarmPopupConfiguration,
        onClose: @escaping () -> Void,
        onSnooze: ((Int) -> Void)? = nil
    ) {
        self.config = config
        self.onClose = onClose
        self.onSnooze = onSnooze
        _backgroundImage = State(initialValue: AlarmImageLoader.shared.cachedImage(
            path: config.background.kind == .image ? config.background.imagePath : nil,
            maxPixel: 1024
        ))
        _mainImage = State(initialValue: AlarmImageLoader.shared.cachedImage(
            path: config.mainImagePath,
            maxPixel: 256
        ))
    }

    private var backgroundImagePath: String? {
        config.background.kind == .image ? config.background.imagePath : nil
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
                        Text(verbatim: config.title)
                            .font(.system(size: 15.5, weight: .bold))
                            .foregroundStyle(primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        closeButton
                    }

                    if !config.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(verbatim: config.content)
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                            .lineSpacing(2)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    snoozeRow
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
        .environment(\.locale, L10n.locale)
        .task(id: backgroundImagePath) {
            backgroundImage = await AlarmImageLoader.shared.load(path: backgroundImagePath, maxPixel: 1024)
        }
        .task(id: config.mainImagePath) {
            mainImage = await AlarmImageLoader.shared.load(path: config.mainImagePath, maxPixel: 256)
        }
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

    /// 关闭区域下方的「稍后 5 / 10 / 15 分钟」胶囊按钮，点击后关掉当前弹窗并排一次临时提醒。
    private var snoozeRow: some View {
        HStack(spacing: 6) {
            Text("稍后")
                .font(.system(size: 9, weight: .medium))
                .foregroundStyle(secondaryText)

            ForEach(Alarm.snoozePresets, id: \.self) { minutes in
                Button {
                    onSnooze?(minutes)
                } label: {
                    Text(L10n.format("%lld 分钟", minutes))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(primaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule().fill(
                                isLightBackground ? Color.black.opacity(0.08) : Color.white.opacity(0.20)
                            )
                        )
                }
                .buttonStyle(.plain)
                .help(L10n.format("%@ 分钟后再提醒一次", String(minutes)))
            }

            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }
}

// MARK: - 提示音

final class AlarmSoundPlayer {
    private var player: AVAudioPlayer?
    private var periodicTimer: Timer?
    private var systemSound: NSSound?

    /// 自定义音频优先；否则用预设系统音；最后兜底 Glass。
    private func resolvedPath(for alarm: Alarm) -> String? {
        // 运行时再校验一次白名单：soundPath 必须位于允许的根目录内且大小受限，
        // soundPreset 必须命中内置白名单（防 `../` 路径穿越），不依赖导入层是否清洗过。
        if let path = AlarmMediaPolicy.sanitizedPath(alarm.soundPath, kind: .audio) {
            return path
        }
        if let path = AlarmMediaPolicy.systemSoundPath(for: alarm.soundPreset) {
            return path
        }
        return AlarmMediaPolicy.systemSoundPath(for: "Glass")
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
                let interval = TimeInterval(AlarmLimits.clamped(
                    alarm.periodicInterval,
                    to: AlarmLimits.periodicInterval
                ))
                let timer = Timer(timeInterval: interval, repeats: true) { [weak audio] _ in
                    guard let audio else { return }
                    audio.currentTime = 0
                    audio.play()
                }
                periodicTimer = timer
                RunLoop.main.add(timer, forMode: .common)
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
            let interval = TimeInterval(AlarmLimits.clamped(
                alarm.periodicInterval,
                to: AlarmLimits.periodicInterval
            ))
            let timer = Timer(timeInterval: interval, repeats: true) { [weak sound] _ in
                sound?.play()
            }
            periodicTimer = timer
            RunLoop.main.add(timer, forMode: .common)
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

final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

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
    /// 滑入 / 滑出动画使用单调时钟（systemUptime），系统时间回拨 / 前拨不会让动画停滞或瞬间完成。
    private var slideStartedAt: TimeInterval?
    private var slideDuration: TimeInterval = 0.3
    private var slideCompletion: (() -> Void)?

    var isShowing: Bool { window != nil }
    /// 当前展示的是否为「试响」预览（试响可被真实提醒打断，且不能覆盖真实提醒）。
    private(set) var isShowingTest = false
    var onDismissed: (() -> Void)?
    /// 「稍后提醒」回调：参数为当前弹窗对应的闹钟与分钟数。
    var onSnooze: ((Alarm, Int) -> Void)?

    func show(_ alarm: Alarm, isTest: Bool = false) {
        // 直接丢弃旧弹窗（含正在滑出的），避免旧动画回调把新弹窗置空
        dismissImmediately()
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
        let screen = preferredScreen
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

        let hosting = FirstMouseHostingView(
            rootView: AlarmPopupView(
                config: config,
                onClose: { [weak self] in
                    self?.close()
                },
                onSnooze: { [weak self] minutes in
                    self?.close()
                    self?.onSnooze?(alarm, minutes)
                }
            )
        )
        hosting.frame = NSRect(origin: .zero, size: size)
        panel.contentView = hosting
        panel.setFrameOrigin(start)
        panel.orderFrontRegardless()

        window = panel
        isShowingTest = isTest

        // NSWindow.animationBehavior == .none 会让 animator() 动画失效，这里改用手动逐帧滑动
        animateWindow(panel, to: target, duration: 0.30)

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
            self.isShowingTest = false
            self.closing = false
            if notify {
                self.onDismissed?()
            }
        }

        if animated {
            let screen = panel.screen ?? preferredScreen
            let screenFrame = screen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            let out = NSPoint(x: screenFrame.maxX + 24, y: panel.frame.origin.y)
            animateWindow(panel, to: out, duration: 0.22) {
                finish()
            }
        } else {
            finish()
        }
    }

    /// 立即丢弃当前弹窗，不做滑出动画；旧动画回调一并取消。
    private func dismissImmediately() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        stopSlide()
        soundPlayer.stop()
        window?.orderOut(nil)
        window = nil
        isShowingTest = false
        closing = false
    }

    /// 收起当前试响预览（仅当它确实是试响时），不给 onDismissed 回调；
    /// 用于真实提醒到点时立即把弹窗让给真实提醒。
    func discardTestPopup() {
        guard isShowingTest else { return }
        dismissImmediately()
    }

    /// 弹窗跟随鼠标所在屏幕，多显示器时不会跑到另一块屏。
    private var preferredScreen: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) }
            ?? NSScreen.main
            ?? NSScreen.screens.first
    }

    private func animateWindow(_ panel: NSPanel, to target: NSPoint, duration: TimeInterval, completion: (() -> Void)? = nil) {
        slideTimer?.invalidate()
        slideFrom = panel.frame.origin
        slideTo = target
        slideStartedAt = ProcessInfo.processInfo.systemUptime
        slideDuration = max(duration, 0.01)
        slideCompletion = completion

        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self, weak panel] _ in
            MainActor.assumeIsolated {
                guard let self, let panel else { return }
                self.tickSlide(panel)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        slideTimer = timer
        tickSlide(panel)
    }

    private func tickSlide(_ panel: NSPanel) {
        guard let startedAt = slideStartedAt else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - startedAt
        let raw = min(max(elapsed / slideDuration, 0), 1)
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
        dismissTimer?.invalidate()
        let duration = TimeInterval(min(max(seconds, 3), 600))
        // 只注册到 .common 一种模式，避免 scheduledTimer + add(.common) 让同一 Timer 挂在重叠模式。
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.close()
            }
        }
        dismissTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
