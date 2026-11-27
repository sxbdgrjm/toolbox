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
        case .notTrusted: return "原生插件未开启完全信任"
        case .missingSpec: return "插件未声明 native"
        case .unsafePath: return "原生插件 dylib 路径不安全"
        case .loadFailed(let message): return "原生插件加载失败：\(message)"
        case .entryClassMissing(let name): return "找不到原生插件入口类：\(name)"
        case .entryInvalid(let name): return "原生插件入口类无效：\(name)"
        case .methodMissing(let name): return "原生插件缺少 makeViewController 方法：\(name)"
        case .viewMissing(let module): return "原生插件没有返回模块视图：\(module)"
        case .entryClassConflict(let name): return "入口类 \(name) 已被其他插件占用；请重启后重试，或让插件使用唯一类名"
        case .restartRequired: return "原生插件已更新，需要重启工具箱才能加载新代码"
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
            NSLog("NativePlugin[\(installed.id)]: 拒绝打开不支持的 URL scheme")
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
        if let existing = loaded[installed.id] {
            // 同一插件的 dylib 已变化：旧代码仍在进程里，不能静默替换。
            guard existing.signature == signature else {
                return .failure(.restartRequired)
            }
            entry = existing.entry
        } else {
            guard let handle = dlopen(dylib.path, RTLD_NOW | RTLD_LOCAL) else {
                let message = String(cString: dlerror())
                return .failure(.loadFailed(message))
            }
            guard let cls = NSClassFromString(spec.entryClass) else {
                dlclose(handle)
                return .failure(.entryClassMissing(spec.entryClass))
            }
            // ObjC 类名是进程全局的；必须确认这个类来自当前 dylib，避免串插件。
            guard let imageName = class_getImageName(cls) else {
                dlclose(handle)
                return .failure(.entryInvalid(spec.entryClass))
            }
            let imagePath = URL(fileURLWithPath: String(cString: imageName))
                .resolvingSymlinksInPath().standardizedFileURL.path
            let expectedPath = dylib.resolvingSymlinksInPath().standardizedFileURL.path
            guard imagePath == expectedPath else {
                dlclose(handle)
                return .failure(.entryClassConflict(spec.entryClass))
            }
            guard let objectClass = cls as? NSObject.Type else {
                dlclose(handle)
                return .failure(.entryInvalid(spec.entryClass))
            }
            let object = objectClass.init()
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
