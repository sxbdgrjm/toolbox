import AppKit
import Combine
import SwiftUI

/// 悬浮面板：非激活（点击不抢前台 App 焦点）、置顶、可拖动、可拖边调整大小。
final class FloatingPanel: NSPanel {
    enum ResizeEdge {
        case right
        case bottom
        case corner
    }

    // 由控制器注入：判断某个点是否可拖动 / 可拖边
    var dragHitTest: ((NSPoint) -> Bool)?
    var onDragEnded: (() -> Void)?
    var wheel: ((NSEvent) -> Bool)?
    var onClick: (() -> Void)?
    var resizeHitTest: ((NSPoint) -> ResizeEdge?)?
    var onResizeEnded: (() -> Void)?

    private var dragStartOrigin: NSPoint?
    private var dragStartMouse: NSPoint?
    private var isDragging = false
    private var isResizing = false
    private var resizeEdge: ResizeEdge?
    private var resizeStartWidth: CGFloat = 0
    private var resizeStartHeight: CGFloat = 0
    private var resizeStartMouse: NSPoint = .zero

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        isMovableByWindowBackground = false
        acceptsMouseMovedEvents = true
        animationBehavior = .none
    }

    /// 悬停在可拖拽边缘时显示缩放光标（之前只有按下才判断，用户很难发现可改大小）。
    override func resetCursorRects() {
        super.resetCursorRects()
        guard frame.width > 80, let contentView else { return }
        let bounds = contentView.bounds
        let edge: CGFloat = 8

        func addCursor(_ rect: NSRect, _ cursor: NSCursor) {
            contentView.addCursorRect(rect, cursor: cursor)
        }

        addCursor(
            NSRect(x: bounds.width - edge, y: 0, width: edge, height: bounds.height),
            .resizeLeftRight
        )
        addCursor(
            NSRect(x: 0, y: 0, width: bounds.width, height: edge),
            .resizeUpDown
        )
        addCursor(
            NSRect(x: bounds.width - edge, y: 0, width: edge, height: edge),
            .resizeLeftRight
        )
    }

    override func setFrame(_ frameRect: NSRect, display flag: Bool) {
        super.setFrame(frameRect, display: flag)
        if let contentView {
            invalidateCursorRects(for: contentView)
        }
    }

    // 非激活面板成为 key 不会激活本 App；配合 becomesKeyOnlyIfNeeded 只在文本输入时成为 key。
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// 在事件层拦截拖拽 / 拖边：用全局鼠标位置移动窗口，比 SwiftUI 手势可靠。
    override func sendEvent(_ event: NSEvent) {
        if event.type == .scrollWheel, wheel?(event) == true { return }
        switch event.type {
        case .leftMouseDown:
            if dragHitTest?(event.locationInWindow) == true {
                dragStartOrigin = frame.origin
                dragStartMouse = NSEvent.mouseLocation
                isDragging = false
            } else if let edge = resizeHitTest?(event.locationInWindow) {
                isResizing = true
                resizeEdge = edge
                resizeStartWidth = frame.width
                resizeStartHeight = frame.height
                resizeStartMouse = NSEvent.mouseLocation
            }
        case .leftMouseDragged:
            if isResizing, let edge = resizeEdge {
                let current = NSEvent.mouseLocation
                let dx = current.x - resizeStartMouse.x
                let dy = current.y - resizeStartMouse.y

                var side = resizeStartWidth
                if edge == .right || edge == .corner {
                    side = resizeStartWidth + dx
                } else if edge == .bottom {
                    side = resizeStartHeight - dy
                }
                side = min(max(side, PanelMetrics.minHeight), PanelMetrics.maxHeight)

                let topEdge = frame.maxY
                let next = NSRect(
                    x: frame.minX,
                    y: topEdge - side,
                    width: side,
                    height: side
                )
                setFrame(next, display: true)
                return
            }
            if let startOrigin = dragStartOrigin, let startMouse = dragStartMouse {
                let current = NSEvent.mouseLocation
                let dx = current.x - startMouse.x
                let dy = current.y - startMouse.y
                if !isDragging && hypot(dx, dy) > 3 { isDragging = true }
                if isDragging {
                    var origin = NSPoint(x: startOrigin.x + dx, y: startOrigin.y + dy)
                    clamp(&origin)
                    setFrameOrigin(origin)
                    return
                }
            }
        case .leftMouseUp:
            if isResizing {
                isResizing = false
                resizeEdge = nil
                onResizeEnded?()
                return
            }
            if dragStartOrigin != nil {
                let wasDragging = isDragging
                dragStartOrigin = nil
                dragStartMouse = nil
                isDragging = false
                if wasDragging {
                    onDragEnded?()
                    return
                } else {
                    onClick?()
                }
            }
        default:
            break
        }
        super.sendEvent(event)
    }

    private func clamp(_ origin: inout NSPoint) {
        // 以鼠标所在屏幕为目标，允许窗口跨到副屏
        let mouse = NSEvent.mouseLocation
        let target = NSScreen.screens.first { $0.frame.contains(mouse) } ?? screen ?? NSScreen.main
        guard let visible = target?.visibleFrame else { return }
        origin.x = min(max(origin.x, visible.minX), visible.maxX - frame.width)
        origin.y = min(max(origin.y, visible.minY), visible.maxY - frame.height)
    }
}

enum BallDock {
    static let handle: CGFloat = 16

    static func snapped(_ frame: CGRect, in visible: CGRect) -> CGRect? {
        var snapped = frame
        if abs(frame.minX - visible.minX) <= 22 {
            snapped.origin.x = visible.minX
        } else if abs(visible.maxX - frame.maxX) <= 22 {
            snapped.origin.x = visible.maxX - frame.width
        } else { return nil }
        return snapped
    }

    static func next(_ selection: ModuleKind?, in modules: [ModuleKind], forward: Bool) -> ModuleKind? {
        guard !modules.isEmpty else { return nil }
        guard let selection, let i = modules.firstIndex(of: selection) else {
            return forward ? modules.first : modules.last
        }
        return modules[(i + (forward ? 1 : -1) + modules.count) % modules.count]
    }
}

final class PanelController {
    private let panel: FloatingPanel
    private let model = PanelModel()
    private let actions = PanelActions()
    private let store = PasteStore()
    private let launcherStore = LauncherStore()
    private let frameAnimator = PanelFrameAnimator()
    private let defaults = UserDefaults(suiteName: SharedKeys.suiteName)

    private var dockFrame: NSRect?
    private var tuckWork: DispatchWorkItem?
    private var wheelTime: TimeInterval = 0
    private var outsideClickMonitor: Any?
    private var permissionTimer: Timer?
    private var searchKeyMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    init() {
        model.themeKind = ThemeKind.load(from: defaults)
        model.customConfig = CustomThemeConfig.load(from: defaults)
        model.isCollapsed = defaults?.boolean(forKey: SharedKeys.isCollapsed) ?? false
        model.accentHex = defaults?.string(forKey: SharedKeys.accentHex)
        model.panelOpacity = defaults?.number(forKey: SharedKeys.panelOpacity) ?? 1
        model.panelRadius = defaults?.number(forKey: SharedKeys.panelRadius).map { CGFloat($0) }
        let heightCustomized = defaults?.bool(forKey: SharedKeys.panelHeightCustomized) ?? false
        let savedHeight = defaults?.number(forKey: SharedKeys.panelHeight).map { CGFloat($0) }
        model.panelHeight = PanelMetrics.resolvedHeight(saved: savedHeight, customized: heightCustomized)
        if !heightCustomized {
            defaults?.set(Double(PanelMetrics.defaultHeight), forKey: SharedKeys.panelHeight)
        }

        let theme = model.theme
        let initialSize = model.isCollapsed
            ? CGSize(width: theme.ballSize, height: theme.ballSize)
            : theme.panelSize

        panel = FloatingPanel(contentRect: NSRect(origin: .zero, size: initialSize))

        let root = PanelView(model: model, store: store, launcherStore: launcherStore, actions: actions)
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: initialSize)
        panel.contentView = hosting
        panel.setContentSize(initialSize)

        panel.dragHitTest = { [weak self] point in
            guard let self else { return false }
            if self.model.isCollapsed { return true }
            return point.y >= self.panel.frame.height - 58
                && point.x <= self.panel.frame.width - 170
        }
        panel.onDragEnded = { [weak self] in
            guard let self else { return }
            self.dockFrame = nil
            self.updateDock()
            self.persistPanelPosition()
        }
        panel.wheel = { [weak self] event in
            guard let self, self.model.isCollapsed, !self.model.isTransitioning else { return false }
            guard event.momentumPhase.isEmpty, event.scrollingDeltaY != 0,
                  event.timestamp - self.wheelTime > 0.18 else { return true }
            self.wheelTime = event.timestamp
            let modules = self.model.home.modules.filter(self.model.isModuleEnabled)
            self.model.wheelSelection = BallDock.next(self.model.wheelSelection, in: modules,
                                                      forward: event.scrollingDeltaY < 0)
            return true
        }
        panel.onClick = { [weak self] in
            guard let self else { return }
            guard self.model.isCollapsed else { return }
            if let module = self.model.wheelSelection {
                self.route(toModule: module)
            } else { self.toggleForm() }
        }
        panel.resizeHitTest = { [weak self] point in
            guard let self, !self.model.isCollapsed else { return nil }
            let onRight = point.x >= self.panel.frame.width - 12
            let onBottom = point.y <= 12
            if onRight && onBottom { return .corner }
            if onRight { return .right }
            if onBottom { return .bottom }
            return nil
        }
        panel.onResizeEnded = { [weak self] in
            guard let self else { return }
            self.model.panelHeight = self.panel.frame.height
            self.defaults?.set(Double(self.panel.frame.height), forKey: SharedKeys.panelHeight)
            self.defaults?.set(true, forKey: SharedKeys.panelHeightCustomized)
            self.persistPanelPosition()
            DistributedNotificationCenter.default().post(
                name: Notification.Name(SharedKeys.themeChangedNotification),
                object: nil
            )
        }

        reloadModules()
        wireActions()
        observePanelHeight()
        MainActor.assumeIsolated { AlarmCenter.shared.activate() }
        restorePosition()
        installSearchKeyMonitor()
        model.accessibilityGranted = Permissions.isAccessibilityTrusted
        refreshAPIKeyStatus()
    }

    deinit {
        removeSearchKeyMonitor()
        stopPermissionPolling()
        removeOutsideClickMonitor()
    }

    /// 原生插件通过 `NativePluginContext.requestPanelHeight` 更新 `model.panelHeight`（已按 PanelMetrics 360...640 clamp）后，
    /// 由这里统一把 NSPanel 同步成合法正方形 frame（保持顶部边缘不动）。
    private func observePanelHeight() {
        model.$panelHeight
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] height in
                self?.applyPanelHeight(height)
            }
            .store(in: &cancellables)
    }

    private func applyPanelHeight(_ height: CGFloat?) {
        guard !model.isCollapsed, !model.isTransitioning, !frameAnimator.isAnimating else { return }
        let side = PanelMetrics.resolvedHeight(saved: height, customized: height != nil)
        guard abs(panel.frame.width - side) > 0.5 || abs(panel.frame.height - side) > 0.5 else { return }
        var frame = panel.frame
        let topEdge = frame.maxY
        frame.size = NSSize(width: side, height: side)
        frame.origin.y = topEdge - side
        panel.setFrame(frame, display: true)
        ensureOnScreen()
    }

    /// 面板为 key 且焦点不在文本输入时，⌘F 打开搜索；搜索态 esc 关闭。
    /// 计算器 / 插件表单等文本输入里的 ⌘F 必须放行给系统默认查找，不能整进程拦截。
    private func installSearchKeyMonitor() {
        searchKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self,
                  self.panel.isVisible,
                  !self.model.isCollapsed,
                  event.window === self.panel,
                  self.panel.isKeyWindow
            else { return event }

            if self.model.pendingTemplate != nil {
                if event.keyCode == 53 { self.model.pendingTemplate = nil; return nil }
                return event
            }
            if event.keyCode == 53, self.model.isSearching {
                self.model.isSearching = false
                self.model.searchQuery = ""
                self.panel.resignKey()
                self.refreshMonitorsForCurrentForm()
                return nil
            }

            let isCommandF = event.modifierFlags.contains(.command)
                && event.charactersIgnoringModifiers?.lowercased() == "f"
            guard isCommandF, !self.isTextInputFocused else { return event }

            if !self.model.isSearching {
                self.model.searchQuery = ""
                self.model.isSearching = true
                self.panel.makeKey()
            }
            return nil
        }
    }

    /// 当前焦点是否在文本输入控件（SwiftUI TextField / NSTextField 的字段编辑器是 NSTextView）。
    private var isTextInputFocused: Bool {
        guard let responder = panel.firstResponder else { return false }
        return responder is NSTextView || responder is NSTextField
    }

    private func removeSearchKeyMonitor() {
        if let searchKeyMonitor {
            NSEvent.removeMonitor(searchKeyMonitor)
        }
        searchKeyMonitor = nil
    }

    // MARK: - 显示 / 隐藏

    // 只缩小窗口本身。避免把看不见的部分放到相邻显示器或拦截下层点击。
    private func revealBall() {
        tuckWork?.cancel()
        guard model.isCollapsed, !model.isTransitioning, let dockFrame,
              panel.frame.width < model.theme.ballSize else { return }
        panel.setFrame(dockFrame, display: true)
    }

    private func updateDock() {
        revealBall()
        guard defaults?.bool(forKey: SharedKeys.ballAutoHide) == true else {
            dockFrame = nil
            return
        }
        guard panel.isVisible, model.isCollapsed, !model.isTransitioning,
              let screen = panel.screen,
              let frame = BallDock.snapped(panel.frame, in: screen.visibleFrame) else { return }
        dockFrame = frame
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.panel.isVisible, self.model.isCollapsed,
                  !self.model.isTransitioning, self.panel.frame == frame,
                  !frame.contains(NSEvent.mouseLocation), NSEvent.pressedMouseButtons == 0 else { return }
            var tab = frame
            tab.size.width = BallDock.handle
            if frame.minX > screen.visibleFrame.midX { tab.origin.x = frame.maxX - tab.width }
            self.panel.setFrame(tab, display: true)
        }
        tuckWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    func toggleVisibility() {
        panel.isVisible ? hide() : show()
    }

    func show() {
        reloadAppearance()
        refreshAPIKeyStatus()
        if !panel.isVisible {
            ensureOnScreen()
            panel.orderFrontRegardless()
            updateDock()
        }
        broadcastVisibility()
        refreshMonitorsForCurrentForm()
    }

    func hide() {
        revealBall()
        model.wheelSelection = nil
        model.pendingTemplate = nil
        model.isSearching = false
        model.searchQuery = ""
        panel.orderOut(nil)
        panel.resignKey()
        stopPermissionPolling()
        removeOutsideClickMonitor()
        broadcastVisibility()
    }

    // MARK: - 展开 / 收起

    func toggleForm() {
        if !panel.isVisible { show() }
        guard !frameAnimator.isAnimating, !model.isTransitioning else { return }

        model.pendingTemplate = nil
        revealBall()
        model.wheelSelection = nil
        let expanding = model.isCollapsed
        let theme = model.theme
        let targetSize = expanding
            ? theme.panelSize
            : CGSize(width: theme.ballSize, height: theme.ballSize)
        let center = CGPoint(x: panel.frame.midX, y: panel.frame.midY)

        model.isTransitioning = true
        if expanding { startPermissionPolling() }

        frameAnimator.animate(
            panel: panel,
            to: targetSize,
            center: center,
            spring: expanding ? theme.expandSpring : theme.collapseSpring
        ) { [weak self] in
            guard let self else { return }
            self.model.isCollapsed = !expanding
            self.model.isTransitioning = false
            if self.model.isCollapsed {
                self.model.isSearching = false
                self.model.searchQuery = ""
                self.panel.resignKey()
            }
            if self.model.isCollapsed, let dock = self.dockFrame,
               NSScreen.screens.contains(where: { $0.visibleFrame.intersects(dock) }) {
                self.panel.setFrame(dock, display: true)
            }
            self.ensureOnScreen()
            if self.model.isCollapsed { self.updateDock() }
            self.persistState()
            NSLog("Toolbox: form=\(self.model.isCollapsed) size=\(self.panel.frame.size)")
            self.refreshMonitorsForCurrentForm()
        }
    }

    // MARK: - 主题

    func cycleTheme() {
        model.themeKind = model.themeKind.next
        model.themeKind.save(to: defaults)
        defaults?.set(model.themeKind.rawValue, forKey: SharedKeys.themeKind)
        panel.invalidateShadow()
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.themeChangedNotification),
            object: nil
        )
    }

    func reloadAppearance() {
        updateDock()
        var changed = false
        let loadedKind = ThemeKind.load(from: defaults)
        if loadedKind != model.themeKind {
            model.themeKind = loadedKind
            changed = true
        }

        let loadedCustom = CustomThemeConfig.load(from: defaults)
        if loadedCustom != model.customConfig {
            model.customConfig = loadedCustom
            changed = true
        }

        let accent = defaults?.string(forKey: SharedKeys.accentHex)
        if accent != model.accentHex {
            model.accentHex = accent
            changed = true
        }

        let opacity = defaults?.number(forKey: SharedKeys.panelOpacity) ?? 1
        if abs(opacity - model.panelOpacity) > 0.001 {
            model.panelOpacity = opacity
            changed = true
        }

        let radius = defaults?.number(forKey: SharedKeys.panelRadius).map { CGFloat($0) }
        if radius != model.panelRadius {
            model.panelRadius = radius
            changed = true
        }

        let heightCustomized = defaults?.bool(forKey: SharedKeys.panelHeightCustomized) ?? false
        let savedHeight = defaults?.number(forKey: SharedKeys.panelHeight).map { CGFloat($0) }
        let height = PanelMetrics.resolvedHeight(saved: savedHeight, customized: heightCustomized)
        if height != model.panelHeight {
            model.panelHeight = height
            changed = true
        }

        if !model.isCollapsed {
            let side = model.theme.panelSize.width
            if abs(panel.frame.width - side) > 1 || abs(panel.frame.height - side) > 1 {
                var frame = panel.frame
                let topEdge = frame.maxY
                frame.size = NSSize(width: side, height: side)
                frame.origin.y = topEdge - side
                panel.setFrame(frame, display: true)
            }
        }

        if changed {
            panel.invalidateShadow()
        }
    }

    private func broadcastVisibility() {
        defaults?.set(panel.isVisible, forKey: SharedKeys.panelVisible)
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.panelVisibilityChangedNotification),
            object: nil
        )
    }

    // MARK: - 打开主 App

    func openMainApp() {
        // 右键菜单/状态栏菜单还在跟踪时，直接激活会被系统忽略。
        // 先让当前事件循环结束，再统一走 NSWorkspace 打开（已运行则激活）。
        DispatchQueue.main.async { [weak self] in
            self?.performOpenMainApp()
        }
    }

    private func performOpenMainApp() {
        // 先收成球，等动画结束再激活主 App；
        // 否则面板的 resignKey 会把刚激活的主 App 顶回后台。
        if panel.isVisible, !model.isCollapsed {
            toggleForm()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
                self?.launchOrActivateMainApp()
            }
        } else {
            launchOrActivateMainApp()
        }
    }

    private func launchOrActivateMainApp() {
        let siblingMain = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("ToolboxMain.app")
        let candidate: URL
        if let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "local.toolbox.main") {
            candidate = app
        } else if FileManager.default.fileExists(atPath: siblingMain.path) {
            candidate = siblingMain
        } else {
            candidate = HostPaths.appBundle
        }

        guard FileManager.default.fileExists(atPath: candidate.path) else {
            presentMissingMainAppAlert()
            return
        }

        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.showSettingsNotification),
            object: nil
        )

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: candidate, configuration: configuration) { [weak self] app, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    NSLog("openMainApp failed: code=\((error as NSError).code)")
                    self.presentMissingMainAppAlert()
                    return
                }
                app?.activate(options: [.activateAllWindows])
            }
        }
    }

    private func presentMissingMainAppAlert() {
        let alert = NSAlert()
        alert.messageText = "未找到主 App"
        alert.informativeText = "请重新安装 Toolbox 后重试，或从「应用程序」文件夹重新打开 Toolbox。"
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func refreshAPIKeyStatus() {
        model.hasAPIKey = AIConfig.hasAPIKey
    }

    func prepareForTermination() {
        removeSearchKeyMonitor()
        stopPermissionPolling()
        removeOutsideClickMonitor()
        panel.orderOut(nil)
        defaults?.set(false, forKey: SharedKeys.panelVisible)
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.panelVisibilityChangedNotification),
            object: nil
        )
    }

    /// 统一路由到内置模块：清空搜索 / 插件 / 原生模块等互斥状态，隐藏时显示、收起时展开。
    private func route(toModule module: ModuleKind) {
        model.pendingTemplate = nil
        model.isSearching = false
        model.searchQuery = ""
        model.activePluginID = nil
        model.activePluginPageID = nil
        model.activeNativeModuleID = nil
        model.isManagingModules = false
        model.activeModule = module
        show()
        if model.isCollapsed {
            expandWhenReady()
        }
    }

    /// 收起球过渡动画期间 `toggleForm` 会直接返回；等动画结束再展开，避免路由指令被吞掉。
    private func expandWhenReady(_ attempt: Int = 0) {
        guard model.isCollapsed else { return }
        if frameAnimator.isAnimating || model.isTransitioning {
            guard attempt < 40 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                self?.expandWhenReady(attempt + 1)
            }
            return
        }
        toggleForm()
    }

    func openAISettings() {
        route(toModule: .ai)
    }

    // MARK: - 粘贴

    private func paste(_ text: String) {
        let granted = Permissions.isAccessibilityTrusted
        model.accessibilityGranted = granted

        let needsRecovery = panel.isKeyWindow
        let target = NSWorkspace.shared.frontmostApplication
        if needsRecovery {
            panel.resignKey()
        }

        PasteService.perform(text, activateTarget: needsRecovery ? target : nil) { [weak self] outcome in
            guard let self else { return }
            self.model.setStatus(outcome.statusText)
            guard outcome.isPasted else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self else { return }
                if !self.model.isCollapsed {
                    self.toggleForm()
                }
            }
        }
    }

    // MARK: - 调试：用真实鼠标事件验证悬浮球可拖动

    func debugPrepareBallAndDrag(dx: CGFloat) {
        if model.isCollapsed {
            debugSimulateDrag(dx: dx)
        } else {
            toggleForm()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.debugSimulateDrag(dx: dx)
            }
        }
    }

    private func debugSimulateDrag(dx: CGFloat) {
        guard model.isCollapsed, let screen = panel.screen ?? NSScreen.main else {
            NSLog("DEBUG drag: panel is not collapsed")
            return
        }
        // CGEvent 使用左上角原点，AppKit 使用左下角，需要翻转 y。
        let startAppKit = CGPoint(x: panel.frame.midX, y: panel.frame.midY)
        let start = CGPoint(x: startAppKit.x, y: screen.frame.height - startAppKit.y)
        let before = panel.frame.origin
        let source = CGEventSource(stateID: .combinedSessionState)

        func post(_ type: CGEventType, _ point: CGPoint) {
            guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                      mouseCursorPosition: point, mouseButton: .left)
            else { return }
            event.post(tap: .cghidEventTap)
        }

        post(.leftMouseDown, start)
        for step in 1...12 {
            let point = CGPoint(x: start.x + dx * CGFloat(step) / 12, y: start.y)
            post(.leftMouseDragged, point)
            usleep(16_000)
        }
        post(.leftMouseUp, CGPoint(x: start.x + dx, y: start.y))

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            NSLog("DEBUG drag: before=\(before) after=\(self.panel.frame.origin) targetDX=\(dx)")
        }
    }

    func persistPanelPosition() {
        persistState()
    }

    private func quitEverything() {
        NSRunningApplication
            .runningApplications(withBundleIdentifier: "local.toolbox.main")
            .forEach { $0.terminate() }
        NSApp.terminate(nil)
    }

    // MARK: - 模块开关

    func setModuleEnabled(_ kind: ModuleKind, _ enabled: Bool) {
        defaults?.set(enabled, forKey: SharedKeys.moduleEnabledKey(kind.moduleID))
        reloadModules()
        DistributedNotificationCenter.default().post(
            name: Notification.Name(SharedKeys.modulesChangedNotification),
            object: nil
        )
    }

    func reloadModules() {
        model.home = HomeLayout(defaults)
        var enabled = Set<String>()
        for kind in ModuleKind.allCases {
            let key = SharedKeys.moduleEnabledKey(kind.moduleID)
            let on = defaults?.object(forKey: key) as? Bool ?? true
            if on { enabled.insert(kind.moduleID) }
        }
        model.enabledModuleIDs = enabled
        if let selected = model.wheelSelection, !enabled.contains(selected.moduleID) {
            model.wheelSelection = nil
        }
        if let active = model.activeModule, !enabled.contains(active.moduleID) {
            model.activeModule = nil
        }
    }

    // MARK: - 位置持久化

    private func restorePosition() {
        guard let defaults, defaults.bool(forKey: SharedKeys.hasOrigin) else {
            centerOnMainScreen()
            return
        }
        let point = NSPoint(
            x: defaults.double(forKey: SharedKeys.originX),
            y: defaults.double(forKey: SharedKeys.originY)
        )
        var frame = NSRect(origin: point, size: panel.frame.size)
        if !model.isCollapsed {
            let side = model.theme.panelSize.width
            frame.size = NSSize(width: side, height: side)
        }
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
            panel.setFrame(frame, display: false)
        } else {
            centerOnMainScreen()
        }
    }

    private func centerOnMainScreen() {
        guard let screen = NSScreen.main else { return }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(
            NSPoint(
                x: visible.midX - size.width / 2,
                y: visible.maxY - size.height - 72
            )
        )
    }

    private func ensureOnScreen() {
        guard let screen = panel.screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        var frame = panel.frame
        if frame.width > visible.width || frame.height > visible.height { return }
        frame.origin.x = min(max(frame.minX, visible.minX), visible.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, visible.minY), visible.maxY - frame.height)
        if frame.origin != panel.frame.origin {
            panel.setFrame(frame, display: true)
        }
    }

    private func persistState() {
        model.themeKind.save(to: defaults)
        defaults?.set(model.isCollapsed, forKey: SharedKeys.isCollapsed)
        let savedX = model.isCollapsed ? (dockFrame ?? panel.frame).minX : panel.frame.minX
        defaults?.set(Double(savedX), forKey: SharedKeys.originX)
        defaults?.set(Double(panel.frame.origin.y), forKey: SharedKeys.originY)
        if !model.isCollapsed {
            defaults?.set(Double(panel.frame.width), forKey: SharedKeys.panelWidth)
            defaults?.set(Double(panel.frame.height), forKey: SharedKeys.panelHeight)
        }
        defaults?.set(true, forKey: SharedKeys.hasOrigin)
    }

    // MARK: - 监视器

    private func refreshMonitorsForCurrentForm() {
        guard panel.isVisible, !model.isCollapsed else {
            stopPermissionPolling()
            removeOutsideClickMonitor()
            return
        }
        startPermissionPolling()
        installOutsideClickMonitor()
    }

    private func installOutsideClickMonitor() {
        guard outsideClickMonitor == nil else { return }
        outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self,
                      self.panel.isVisible,
                      !self.model.isCollapsed,
                      !self.model.isTransitioning
                else { return }
                if !self.panel.frame.contains(NSEvent.mouseLocation) {
                    self.toggleForm()
                }
            }
        }
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickMonitor {
            NSEvent.removeMonitor(outsideClickMonitor)
        }
        outsideClickMonitor = nil
    }

    private func startPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self else { return }
            let granted = Permissions.isAccessibilityTrusted
            if granted != self.model.accessibilityGranted {
                self.model.accessibilityGranted = granted
            }
        }
    }

    private func stopPermissionPolling() {
        permissionTimer?.invalidate()
        permissionTimer = nil
    }

    // MARK: - 动作接线

    private func wireActions() {
        actions.insertTemplate = { [weak self] template in
            guard let self else { return }
            guard template.isDynamic else {
                self.store.touch(id: template.id)
                self.paste(template.content)
                return
            }
            guard let plan = TemplatePlan(template) else {
                self.model.setStatus("模板或变量数量超限")
                return
            }
            if plan.needsClipboard || !plan.fields.isEmpty {
                self.model.pendingTemplate = plan
            } else {
                self.actions.finishTemplate(plan, [:])
            }
        }
        actions.finishTemplate = { [weak self] plan, values in
            guard let self else { return }
            self.model.pendingTemplate = nil
            guard self.store.templates.contains(plan.template) else {
                self.model.setStatus("模板已变更，请重新选择")
                return
            }
            let clip = plan.needsClipboard ? NSPasteboard.general.string(forType: .string) : nil
            guard let text = plan.render(values: values, clipboard: clip) else {
                self.model.setStatus("缺少文本或结果超过 1 MB")
                return
            }
            self.store.touch(id: plan.template.id)
            self.paste(text)
        }
        actions.paste = { [weak self] text in self?.paste(text) }
        actions.openModule = { [weak self] module in self?.route(toModule: module) }
        actions.ballHover = { [weak self] inside in
            guard let self, self.model.isCollapsed, !self.model.isTransitioning else { return }
            if inside { self.revealBall() }
            else {
                self.model.wheelSelection = nil
                if NSEvent.pressedMouseButtons == 0 && self.panel.frame.width > BallDock.handle {
                    self.updateDock()
                }
            }
        }
        actions.toggleForm = { [weak self] in self?.toggleForm() }
        actions.cycleTheme = { [weak self] in self?.cycleTheme() }
        actions.requestPermission = { Permissions.promptForAccessibility() }
        actions.openMainApp = { [weak self] in self?.openMainApp() }
        actions.hidePanel = { [weak self] in self?.hide() }
        actions.showPanel = { [weak self] in self?.show() }
        actions.quit = { [weak self] in self?.quitEverything() }
        actions.becomeKey = { [weak self] in
            guard let self, !self.model.isCollapsed else { return }
            self.panel.makeKey()
        }
        actions.resignKey = { [weak self] in
            self?.panel.resignKey()
        }
        actions.moveModule = { [weak self] kind, target in
            guard let self else { return }
            var layout = self.model.home
            guard layout.move(kind.moduleID, to: target.moduleID) else {
                self.model.setStatus("置顶与普通模块请分别排序")
                return
            }
            self.model.home = layout
            layout.save(self.defaults)
        }
        actions.togglePin = { [weak self] kind in
            guard let self else { return }
            self.model.home.togglePin(kind.moduleID)
            self.model.home.save(self.defaults)
        }
        actions.setModuleEnabled = { [weak self] kind, enabled in
            self?.setModuleEnabled(kind, enabled)
        }
    }
}
