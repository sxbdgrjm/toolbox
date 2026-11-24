import Foundation

/// 统一 App 后的路径：主 App 是 Toolbox.app，Agent 是它内部 Helper。
enum HostPaths {
    /// 最外层 Toolbox.app；Agent helper 会向上找到宿主 App。
    static var appBundle: URL {
        var url = Bundle.main.bundleURL.standardizedFileURL
        while url.path != "/" {
            if url.lastPathComponent == "Toolbox.app" { return url }
            if url.pathExtension == "app", url.lastPathComponent != "ToolboxAgent.app" {
                return url
            }
            url.deleteLastPathComponent()
        }
        return Bundle.main.bundleURL
    }

    /// 插件目录内可直接被脚本使用的环境变量值。
    static var appBundlePath: String { appBundle.path }

    static var pluginSupportDirectory: URL {
        FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Toolbox/plugins", isDirectory: true)
    }
}
