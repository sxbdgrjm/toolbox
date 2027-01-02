import AppKit
import SwiftUI

/// 离屏渲染设置窗口预览图（`ToolboxMain --self-test`）。
/// 用真实 NSWindow + NSHostingView 快照，保证 TextField / Picker / 材质都能正确出图。
enum MainPreview {
    // SwiftUI 可能在 applicationDidFinishLaunching 之前创建第一个设置窗口。
    // 从进程入口开始隔离，避免预览时触发真实插件清理或更新事务恢复。
    static let isRendering = CommandLine.arguments.contains("--self-test")
    static let previewSuiteName = "local.toolbox.preview.\(UUID().uuidString)"
    private static let root = FileManager.default.temporaryDirectory
        .appendingPathComponent(previewSuiteName, isDirectory: true)

    @MainActor static let pluginStore = PluginStore(
        directory: root.appendingPathComponent("plugins", isDirectory: true),
        observesChanges: false, defaults: previewDefaults
    )

    @MainActor static func makeUpdateController() -> UpdateController {
        let manager = UpdateManager(supportDirectory: root, defaults: previewDefaults, signApp: false)
        return UpdateController(manager: manager, pluginStore: pluginStore, defaults: previewDefaults)
    }

    static var previewDefaults: UserDefaults? {
        UserDefaults(suiteName: previewSuiteName)
    }

    @MainActor
    static func run() -> Bool {
        defer {
            previewDefaults?.removePersistentDomain(forName: previewSuiteName)
            try? FileManager.default.removeItem(at: root)
        }
        resetPreviewDefaults(themeKind: "frosted")
        if L10n.effectiveLanguage == .en {
            let required = SettingsView.Page.allCases.map(\.rawValue) + ["已同步最新 AI 配置", "系统登录项：已生效", "基础设置", "功能扩展", "系统与维护"]
            // 版本管理页的状态/确认弹窗不走预览画面，单独核对英文键，避免再次出现中文状态。
            let updateKeys = [
                "正在校验升级包…", "正在安装 v%@ 并重新签名…", "已安装 v%@，正在重启…",
                "已安装 v%@，重启失败；请手动退出后重新打开", "已安装 v%@，重启后生效",
                "正在回滚到 v%@…", "已回滚到 v%@，正在重启…",
                "已回滚到 v%@，重启失败；请手动退出后重新打开", "已回滚到 v%@，重启后生效",
                "核心文件 %lld", "插件 %lld", "移除插件 %lld", "数据迁移 %lld", "退出码",
            ]
            let transfer = DataTransferStatus()
            transfer.begin(requestID: "active", isImport: true)
            transfer.completeFromBridge(requestID: "stale", ok: true, message: "")
            guard transfer.isBusy, transfer.message == "Importing…" else { return false }
            transfer.completeFromBridge(requestID: "active", ok: false, message: "与悬浮窗的连接中断")
            guard L10n.t(CustomFontChoice.rounded.displayName) == "Rounded",
                  L10n.t("圆角") == "Corner Radius",
                  transfer.isError, !transfer.isBusy,
                  transfer.message == L10n.t("与悬浮窗的连接中断"),
                  L10n.format("导入插件「%@」？", "Demo") == "Import “Demo”?",
                  L10n.format("已导入，但安装脚本失败（退出码 %lld）", 7).contains("exit code 7") else { return false }
            let statusKeys = [
                "已应用预设：%@", "重置失败：%@", "已导出：%@", "已删除：%@", "已开启完全信任：%@",
                "本次新增权限：%@", "与悬浮窗的连接中断", "正在导出…", "旧版或不完整的日志，已隐藏原文",
                "导入完成：模板 %lld、快捷方式 %lld、闹钟 %lld、AI 对话 %lld",
            ]
            guard statusKeys.allSatisfy({ L10n.t($0) != $0 }),
                  required.allSatisfy({ L10n.t($0) != $0 }),
                  updateKeys.allSatisfy({ L10n.t($0) != $0 }) else {
                print("[preview] missing English settings translation")
                return false
            }
        }
        let normal = render(name: "preview-settings.png", height: 610)
        let pages = SettingsView.Page.allCases.dropFirst().map { page in
            render(name: "preview-settings-\(String(describing: page)).png", height: 610, page: page)
        }

        resetPreviewDefaults(themeKind: "custom")
        let custom = render(name: "preview-settings-custom.png", height: 940, page: .appearance)
        resetPreviewDefaults(themeKind: "flat")
        let flat = render(name: "preview-settings-flat.png", height: 610)
        resetPreviewDefaults(themeKind: "frosted")
        let dark = render(name: "preview-settings-dark.png", height: 610, dark: true)
        let compact = SettingsView.Page.allCases.dropFirst().map { page in
            render(name: "preview-settings-\(page)-dark.png", height: 520, page: page, dark: true, width: 772)
        }
        return normal && pages.allSatisfy { $0 } && custom && dark && flat && compact.allSatisfy { $0 }
    }

    private static func resetPreviewDefaults(themeKind: String) {
        previewDefaults?.removePersistentDomain(forName: previewSuiteName)
        previewDefaults?.set("enabled", forKey: "launchAtLogin.actual")
        previewDefaults?.set(true, forKey: DataTransferBridge.launchAtLoginKey)
        previewDefaults?.set(themeKind, forKey: SharedKeys.themeKind)
        previewDefaults?.set("0071E3", forKey: SharedKeys.accentHex)
        previewDefaults?.set(Double(PanelMetrics.defaultHeight), forKey: SharedKeys.panelWidth)
        previewDefaults?.set(Double(PanelMetrics.defaultHeight), forKey: SharedKeys.panelHeight)
    }

    @MainActor
    private static func render(name: String, height: CGFloat, page: SettingsView.Page = .general, dark: Bool = false, width: CGFloat = 830) -> Bool {
        let size = CGSize(width: width, height: height)
        let content = ZStack {
            Color(white: 0.80)
            SettingsView(page: page, previewHeight: height)
                .environment(\.colorScheme, dark ? .dark : .light)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
        }
        .frame(width: size.width + 56, height: size.height + 56)

        return writePNG(content, name: name, dark: dark, size: CGSize(width: size.width + 56, height: size.height + 56))
    }

    @MainActor
    private static func writePNG<Content: View>(_ content: Content, name: String, dark: Bool, size: CGSize) -> Bool {
        let hosting = NSHostingView(rootView: content)
        hosting.frame = NSRect(origin: .zero, size: size)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.contentView = hosting

        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.30))
        window.displayIfNeeded()

        defer {
            window.orderOut(nil)
            window.contentView = nil
        }

        guard
            let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds),
            let tiffData = { () -> Data? in
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                rep.size = size
                return rep.representation(using: .png, properties: [:])
            }()
        else {
            print("[preview] render failed for \(name)")
            return false
        }

        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/previews", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        do {
            try tiffData.write(to: url)
            if ["preview-settings-home.png", "preview-settings-home-dark.png"].contains(name), !testModuleRows(in: window, hosting: hosting) {
                print("[preview] module row drag failed")
                return false
            }
            print("[preview] written: \(url.lastPathComponent) \(rep.pixelsWide)x\(rep.pixelsHigh)")
            return true
        } catch {
            print("[preview] write failed: \(error)")
            return false
        }
    }

    @MainActor
    private static func testModuleRows(in window: NSWindow, hosting: NSView) -> Bool {
        func surfaces(_ view: NSView) -> [ModuleDragSurface] {
            if let slot = view as? ModuleDragSurface { return [slot] }
            return view.subviews.flatMap(surfaces)
        }
        let slots = surfaces(hosting)
        func point(_ kind: ModuleKind) -> NSPoint? {
            guard let slot = slots.first(where: { $0.kind == kind }) else { return nil }
            return slot.convert(NSPoint(x: slot.bounds.midX, y: slot.bounds.midY), to: nil)
        }
        guard let start = point(.paste), let end = point(.calculator) else { return false }
        for (type, location) in [(NSEvent.EventType.leftMouseDown, start),
                                 (.leftMouseDragged, end), (.leftMouseUp, end)] {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
            NSApp.sendEvent(event)
        }
        let moved = HomeLayout(previewDefaults).modules.prefix(3) == [.launcher, .calculator, .paste]
        HomeLayout().save(previewDefaults, notify: false)
        print("[preview] module row drag moved=\(moved)")
        return moved
    }
}
