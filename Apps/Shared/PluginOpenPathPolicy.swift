import AppKit
import Foundation

/// `open_path` 的打开边界（C04-01）。
/// 标准模式不得直接打开 App / 脚本 / 可执行文件 / 包；必须让用户通过系统选择面板明确选择普通文档或文件夹。
enum PluginOpenPathPolicy {
    private static let executableExtensions: Set<String> = [
        "app", "command", "tool", "sh", "bash", "zsh", "fish", "ksh",
        "swift", "py", "rb", "pl", "php", "js", "mjs", "cjs",
        "scpt", "scptd", "applescript", "workflow", "action",
        "pkg", "mpkg", "dmg", "bundle", "framework", "plugin", "kext", "xpc",
    ]

    static func requiresUserSelection(isTrusted: Bool) -> Bool {
        !isTrusted
    }

    static func isExecutableOrBundle(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        if executableExtensions.contains(ext) { return true }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            return false
        }
        if isDir.boolValue {
            // App / .command 包 / 其它 bundle：在 macOS 上均可能执行代码。
            if NSWorkspace.shared.isFilePackage(atPath: url.path) { return true }
            if ext == "app" || ext == "command" { return true }
            return false
        }
        if FileManager.default.isExecutableFile(atPath: url.path) { return true }
        if let values = try? url.resourceValues(forKeys: [.isExecutableKey]), values.isExecutable == true {
            return true
        }
        return false
    }

    /// 标准模式下，用户从 NSOpenPanel 选中的路径还必须通过这个白名单：只允许普通文档或普通文件夹。
    static func isAllowedStandardSelection(_ url: URL) -> Bool {
        let resolved = url.resolvingSymlinksInPath().standardizedFileURL
        guard FileManager.default.fileExists(atPath: resolved.path) else { return false }
        let values = try? resolved.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
        if values?.isSymbolicLink == true { return false }
        if isExecutableOrBundle(resolved) { return false }
        if values?.isDirectory == true {
            return values?.isPackage != true
        }
        return values?.isDirectory == false
    }
}
