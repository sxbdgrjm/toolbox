import AppKit
import Foundation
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

    var errorDescription: String? {
        switch self {
        case .notTrusted: return "原生插件未开启完全信任"
        case .missingSpec: return "插件未声明 native"
        case .unsafePath: return "原生插件 dylib 路径不安全"
        case .loadFailed(let message): return "原生插件加载失败：\(message)"
        case .entryClassMissing(let name): return "找不到原生插件入口类：\(name)"
        case .entryInvalid(let name): return "原生插件入口类无效：\(name)"
        case .methodMissing(let name): return "原生插件缺少 makeViewController 方法：\(name)"
        case .viewMissing(let module): return "原生插件没有返回模块视图：\(module)"
        }
    }
}

/// 原生插件上下文：把宿主主题/目录/状态服务暴露给 dylib。
final class NativePluginContext: NSObject, ToolboxPluginContextProtocol {
    private let installed: PluginStore.InstalledPlugin
    private let theme: ThemeTokens
    private weak var model: PanelModel?

    init(installed: PluginStore.InstalledPlugin, theme: ThemeTokens, model: PanelModel) {
        self.installed = installed
        self.theme = theme
        self.model = model
    }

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
        installed.directory.appendingPathComponent("output", isDirectory: true).path
    }

    func setStatus(_ text: String) {
        model?.setStatus(text)
    }

    func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    func requestPanelHeight(_ height: Double) {
        model?.panelHeight = CGFloat(max(320, min(900, height)))
    }

    func log(_ message: String) {
        NSLog("NativePlugin[\(installed.id)]: %@", message)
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

    func makeViewController(
        installed: PluginStore.InstalledPlugin,
        moduleID: String,
        theme: ThemeTokens,
        model: PanelModel,
        isTrusted: Bool
    ) -> Result<NSViewController, NativePluginError> {
        guard isTrusted else { return .failure(.notTrusted) }
        guard let spec = installed.manifest.native else { return .failure(.missingSpec) }
        guard let module = spec.modules.first(where: { $0.id == moduleID }) else {
            return .failure(.viewMissing(moduleID))
        }

        let dylib = installed.directory.appendingPathComponent(spec.dylib).standardizedFileURL
        let root = installed.directory.standardizedFileURL.path
        guard dylib.path.hasPrefix(root + "/") else { return .failure(.unsafePath) }
        guard FileManager.default.fileExists(atPath: dylib.path) else {
            return .failure(.loadFailed("dylib 不存在：\(spec.dylib)"))
        }

        let attrs = try? FileManager.default.attributesOfItem(atPath: dylib.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let signature = "\(dylib.path)|\(size)|\(modified)"

        let entry: NSObject
        if let existing = loaded[installed.id], existing.signature == signature {
            entry = existing.entry
        } else {
            // 不 dlclose 旧句柄：旧页面可能仍持有 dylib 中的代码，卸载会崩溃。
            // 重新导入后新句柄替换缓存，旧句柄留到进程退出。
            loaded[installed.id] = nil
            guard let handle = dlopen(dylib.path, RTLD_NOW | RTLD_LOCAL) else {
                let message = String(cString: dlerror())
                return .failure(.loadFailed(message))
            }
            guard let cls = NSClassFromString(spec.entryClass) as? NSObject.Type else {
                dlclose(handle)
                return .failure(.entryClassMissing(spec.entryClass))
            }
            let object = cls.init()
            guard let nsObject = object as? NSObject else {
                dlclose(handle)
                return .failure(.entryInvalid(spec.entryClass))
            }
            let selector = NSSelectorFromString("makeViewControllerWithModuleID:context:")
            guard nsObject.responds(to: selector) else {
                dlclose(handle)
                return .failure(.methodMissing(spec.entryClass))
            }
            loaded[installed.id] = Loaded(signature: signature, handle: handle, entry: nsObject)
            entry = nsObject
        }

        let context = NativePluginContext(installed: installed, theme: theme, model: model)
        let selector = NSSelectorFromString("makeViewControllerWithModuleID:context:")
        guard entry.responds(to: selector) else {
            return .failure(.methodMissing(spec.entryClass))
        }
        guard let result = entry.perform(selector, with: module.id as NSString, with: context),
              let viewController = result.takeUnretainedValue() as? NSViewController else {
            return .failure(.viewMissing(module.title))
        }
        return .success(viewController)
    }

    func unload(pluginID: String) {
        if let entry = loaded.removeValue(forKey: pluginID) {
            dlclose(entry.handle)
        }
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

    func updateNSViewController(_ nsViewController: NSViewController, context: Context) {}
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
