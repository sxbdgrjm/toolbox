import AppKit

/// 原生插件可调用的宿主上下文。插件编译时需包含本文件；宿主端保持同名 @objc 协议。
@objc public protocol ToolboxPluginContextProtocol: NSObjectProtocol {
    var pluginID: String { get }
    var pluginName: String { get }
    var themeName: String { get }
    var accentHex: String { get }
    var panelWidth: Double { get }
    var panelHeight: Double { get }
    var pluginDirectoryPath: String { get }
    var dataDirectoryPath: String { get }

    func setStatus(_ text: String)
    func openURL(_ url: URL)
    func copyToClipboard(_ text: String)
    func requestPanelHeight(_ height: Double)
    func log(_ message: String)
}

/// 原生插件入口。宿主从 manifest.native.entryClass 找到类并实例化。
/// 插件类必须继承 NSObject，并显式标注 @objc(ClassName)。
@objc public protocol ToolboxNativePlugin: NSObjectProtocol {
    func makeViewController(moduleID: String, context: ToolboxPluginContextProtocol) -> NSViewController?
    @objc optional func didCloseModule(moduleID: String)
}
