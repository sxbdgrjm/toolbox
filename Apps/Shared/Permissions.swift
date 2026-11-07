import AppKit
import ApplicationServices

enum Permissions {
    /// 辅助功能权限：合成 ⌘V 与读取焦点元素的前提。
    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 弹系统授权提示（异步，返回值是当前状态而非授权结果）。
    static func promptForAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    /// 打开「系统设置 → 隐私与安全性 → 辅助功能」。
    static func openAccessibilitySettings() {
        let string = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        if let url = URL(string: string) {
            NSWorkspace.shared.open(url)
        }
    }
}
