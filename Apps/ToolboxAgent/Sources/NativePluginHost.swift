import AppKit
import Foundation
import ObjectiveC.runtime
import SwiftUI

enum NativePluginError: LocalizedError {
    case notTrusted
    case missingSpec
    case unsafePath
    case loadFailed(String)
    case entryClassMissing(String)
    case entryInvalid(String)
    case methodMissing(String)
    case viewMissing(String)
    case entryClassConflict(String)
    case restartRequired

    var errorDescription: String? {
        switch self {
        case .notTrusted: return L10n.t("原生插件未开启完全信任")
        case .missingSpec: return L10n.t("插件未声明 native")
        case .unsafePath: return L10n.t("原生插件 dylib 路径不安全")
        case .loadFailed(let message): return L10n.format("原生插件加载失败：%@", message)
        case .entryClassMissing(let name): return L10n.format("找不到原生插件入口类：%@", name)
        case .entryInvalid(let name): return L10n.format("原生插件入口类无效：%@", name)
        case .methodMissing(let name): return L10n.format("原生插件缺少 makeViewController 方法：%@", name)
        case .viewMissing(let module): return L10n.format("原生插件没有返回模块视图：%@", module)
        case .entryClassConflict(let name): return L10n.format("入口类 %@ 已被其他插件占用；请重启后重试，或让插件使用唯一类名", name)
        case .restartRequired: return L10n.t("原生插件已更新，需要重启工具箱才能加载新代码")
        }
    }
}

/// 原生插件上下文：把宿主主题/目录/状态服务暴露给 dylib。
final class NativePluginContext: NSObject, ToolboxPluginContextProtocol {
    private let installed: PluginStore.InstalledPlugin
    private var theme: ThemeTokens
    private weak var model: PanelModel?

    init(installed: PluginStore.InstalledPlugin, theme: ThemeTokens, model: PanelModel) {
        self.installed = installed
        self.theme = theme
        self.model = model
    }

    /// C10-03：主题切换时只更新上下文，不重建原生模块视图。
    func updateTheme(_ newTheme: ThemeTokens) { theme = newTheme }

    var pluginID: String { installed.id }
    var pluginName: String { installed.manifest.name }
    var themeName: String {
        switch theme.kind {
        case .flat: return "flat"
        case .frosted: return "frosted"
        case .custom: return "custom"
        }
    }
    var accentHex: String { installed.manifest.displayTintHex }
    var panelWidth: Double { Double(theme.panelSize.width) }
    var panelHeight: Double { Double(theme.panelSize.height) }
    var pluginDirectoryPath: String { installed.directory.path }
    var dataDirectoryPath: String {
        let output = installed.directory.appendingPathComponent("output", isDirectory: true)
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        return output.path
    }

    func setStatus(_ text: String) {
        model?.setStatus(text)
    }

    func openURL(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme) else {
            NSLog("NativePlugin: 拒绝打开不支持的 URL scheme")
            return
        }
        NSWorkspace.shared.open(url)
    }

    func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func requestPanelHeight(_ height: Double) {
        guard height.isFinite else { return }
        // 与主题/面板尺寸范围统一；PanelController 监听 model.$panelHeight 统一调整 NSPanel。
        let clamped = min(max(CGFloat(height), PanelMetrics.minHeight), PanelMetrics.maxHeight)
        model?.panelHeight = clamped
    }

    func log(_ message: String) {
        AppLog.nativeEvent(message)
    }
}

/// 加载原生插件 dylib，缓存入口对象；只有用户完全信任的插件才会被调用。
@MainActor
final class NativePluginHost {
    static let shared = NativePluginHost()

    private struct Loaded {
        let signature: String
        let handle: UnsafeMutableRawPointer
        let entry: NSObject
    }

    private var loaded: [String: Loaded] = [:]
    private var activeContexts: [String: NativePluginContext] = [:]
    /// C27-07：dlopen 后加载失败但已持有引用的 handle；不 dlclose，重试直接要求重启。
    private var failedHandles: [String: UnsafeMutableRawPointer] = [:]

    private init() {
        // R3-14：卸载 / 升级移除后清理宿主侧引用（不强行 dlclose 已注册的 ObjC 类，C08-05）。
        PluginStore.onPluginRemoved = { id in
            Task { @MainActor in NativePluginHost.shared.releasePlugin(id) }
        }
    }

    /// 关闭某个原生模块时释放上下文（幂等）。稳定视图 id 下切主题/收起/停用/撤销信任都会走到这里。
    @MainActor
    static func didCloseModule(pluginID: String, moduleID: String) {
        shared.activeContexts.removeValue(forKey: "\(pluginID)/\(moduleID)")
    }

    @MainActor
    func updateTheme(pluginID: String, moduleID: String, theme: ThemeTokens) {
        activeContexts["\(pluginID)/\(moduleID)"]?.updateTheme(theme)
    }

    /// 插件被卸载或撤销信任后清理宿主侧引用；已注册的 Objective-C 类不强行 dlclose（避免已卸代码残留）。
    @MainActor
    func releasePlugin(_ pluginID: String) {
        activeContexts = activeContexts.filter { !$0.key.hasPrefix(pluginID + "/") }
        loaded.removeValue(forKey: pluginID)
        failedHandles.removeValue(forKey: pluginID)
    }

    func makeViewController(
        installed: PluginStore.InstalledPlugin,
        moduleID: String,
        theme: ThemeTokens,
        model: PanelModel,
        isTrusted: Bool
    ) -> Result<NSViewController, NativePluginError> {
        let trace = AppLog.trace(.nativeLoad)
        defer { trace?.finish() }
        guard isTrusted else { return .failure(.notTrusted) }
        guard let spec = installed.manifest.native else { return .failure(.missingSpec) }
        guard let module = spec.modules.first(where: { $0.id == moduleID }) else {
            return .failure(.viewMissing(moduleID))
        }

        let dylib = installed.directory.appendingPathComponent(spec.dylib).resolvingSymlinksInPath().standardizedFileURL
        let root = installed.directory.resolvingSymlinksInPath().standardizedFileURL.path
        guard dylib.path.hasPrefix(root + "/") else { return .failure(.unsafePath) }
        guard FileManager.default.fileExists(atPath: dylib.path) else {
            return .failure(.loadFailed(L10n.format("dylib 不存在：%@", spec.dylib)))
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: dylib.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let inode = (attrs?[.systemFileNumber] as? NSNumber)?.int64Value ?? 0
        let signature = "\(dylib.path)|\(size)|\(modified)|\(inode)"

        let entry: NSObject
        if let existing = loaded[installed.id] {
            // 同一插件的 dylib 已变化：旧代码仍在进程里，不能静默替换。
            guard existing.signature == signature else {
                return .failure(.restartRequired)
            }
            entry = existing.entry
        } else {
            // C27-07：区分“本插件旧 dylib 已注册（需重启热更新）”与“其它类同名冲突（应提示改名）”。
            if let existingClass = NSClassFromString(spec.entryClass) {
                if let image = class_getImageName(existingClass) {
                    let existingPath = URL(fileURLWithPath: String(cString: image))
                        .resolvingSymlinksInPath().standardizedFileURL.path
                    if existingPath == dylib.path { return .failure(.restartRequired) }
                }
                return .failure(.entryClassConflict(spec.entryClass))
            }
            if failedHandles[installed.id] != nil {
                return .failure(.restartRequired)
            }
            guard let handle = dlopen(dylib.path, RTLD_NOW | RTLD_LOCAL) else {
                let message = String(cString: dlerror())
                return .failure(.loadFailed(message))
            }
            guard let cls = NSClassFromString(spec.entryClass) else {
                // C26-11/C27-07：dlopen 成功后的 handle 不再 dlclose；保存以避免重试重复 dlopen。
                failedHandles[installed.id] = handle
                return .failure(.entryClassMissing(spec.entryClass))
            }
            // ObjC 类名是进程全局的；必须确认这个类来自当前 dylib，避免串插件。
            guard let imageName = class_getImageName(cls) else {
                // 不再 dlclose：ObjC 类可能已注册，卸载代码有崩溃风险（C08-05）。
                failedHandles[installed.id] = handle
                return .failure(.entryInvalid(spec.entryClass))
            }
            let imagePath = URL(fileURLWithPath: String(cString: imageName))
                .resolvingSymlinksInPath().standardizedFileURL.path
            let expectedPath = dylib.resolvingSymlinksInPath().standardizedFileURL.path
            guard imagePath == expectedPath else {
                failedHandles[installed.id] = handle
                return .failure(.entryClassConflict(spec.entryClass))
            }
            guard let objectClass = cls as? NSObject.Type else {
                failedHandles[installed.id] = handle
                return .failure(.entryInvalid(spec.entryClass))
            }
            let object = objectClass.init()
            guard let nsObject = object as? NSObject else {
                failedHandles[installed.id] = handle
                return .failure(.entryInvalid(spec.entryClass))
            }
            let selector = NSSelectorFromString("makeViewControllerWithModuleID:context:")
            guard nsObject.responds(to: selector) else {
                failedHandles[installed.id] = handle
                return .failure(.methodMissing(spec.entryClass))
            }
            loaded[installed.id] = Loaded(signature: signature, handle: handle, entry: nsObject)
            entry = nsObject
        }

        let context = NativePluginContext(installed: installed, theme: theme, model: model)
        activeContexts["\(installed.id)/\(module.id)"] = context
        let selector = NSSelectorFromString("makeViewControllerWithModuleID:context:")
        guard entry.responds(to: selector) else {
            return .failure(.methodMissing(spec.entryClass))
        }
        guard let result = entry.perform(selector, with: module.id as NSString, with: context),
              let viewController = result.takeUnretainedValue() as? NSViewController else {
            return .failure(.viewMissing(module.title))
        }
        trace?.success = true
        return .success(viewController)
    }
}

/// 把原生插件的 NSViewController 嵌入 SwiftUI 面板。
struct NativePluginContainer: NSViewControllerRepresentable {
    let installed: PluginStore.InstalledPlugin
    let module: NativeModuleSpec
    let theme: ThemeTokens
    let model: PanelModel
    let isTrusted: Bool
    let onNotify: (String) -> Void

    func makeNSViewController(context: Context) -> NSViewController {
        switch NativePluginHost.shared.makeViewController(
            installed: installed,
            moduleID: module.id,
            theme: theme,
            model: model,
            isTrusted: isTrusted
        ) {
        case .success(let controller):
            return controller
        case .failure(let error):
            return NSHostingController(rootView: NativePluginErrorView(message: error.localizedDescription))
        }
    }

    func updateNSViewController(_ nsViewController: NSViewController, context: Context) {
        // 主题更新只刷新宿主上下文；稳定视图 id 保持原生模块状态与运行任务。
        NativePluginHost.shared.updateTheme(pluginID: installed.id, moduleID: module.id, theme: theme)
    }
}

private struct NativePluginErrorView: View {
    let message: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 20))
            Text(message)
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(16)
    }
}
