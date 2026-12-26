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

    /// 清除旧的辅助功能授权（Toolbox 主 App 的旧条目 + Agent）。
    /// macOS 27 下旧条目的 csreq 不匹配新 cdhash 时，光关/开开关不会更新绑定。
    static func resetAccessibilityAuthorization() -> Result<Void, Error> {
        for bundleID in ["local.toolbox.main", "local.toolbox.agent"] {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            process.arguments = ["reset", "Accessibility", bundleID]
            process.standardInput = FileHandle.nullDevice
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do {
                try process.run()
                // 顺序很重要：必须先持续读取管道直到 EOF，再 waitUntilExit；
                // 反过来（先等退出再读）在子进程输出超过管道缓冲时才会真的互相等待。
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else {
                    let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    return .failure(NSError(domain: "Toolbox.Permissions", code: 1,
                                            userInfo: [NSLocalizedDescriptionKey: output.isEmpty ? "tccutil 重置失败" : output]))
                }
            } catch {
                return .failure(error)
            }
        }
        return .success(())
    }

    /// 自动打开系统设置失败时给用户的手动指引（英文翻译见 en.lproj/Localizable.strings）。
    static let accessibilitySettingsManualHint = "请手动打开 系统设置 → 隐私与安全性 → 辅助功能"

    /// 打开「系统设置 → 隐私与安全性 → 辅助功能 / 设备控制和数据访问」。
    /// macOS 27 起旧 Privacy_Accessibility URL 已不能稳定直达，优先新 URL，再回退旧 URL。
    /// 返回两个候选 URL 是否至少有一个被系统接受；都失败时由调用方提示用户手动前往。
    @discardableResult
    static func openAccessibilitySettings() -> Bool {
        let newString = "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        let oldString = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        let macOS27 = ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)
        )
        let candidates = macOS27 ? [newString, oldString] : [oldString, newString]
        for string in candidates {
            if let url = URL(string: string), NSWorkspace.shared.open(url) {
                return true
            }
        }
        return false
    }

    /// 自动打开系统设置失败时的标准提示：明确告诉用户手动前往的位置。
    static func presentAccessibilitySettingsFallbackAlert() {
        let alert = NSAlert()
        alert.messageText = "无法自动打开系统设置"
        alert.informativeText = accessibilitySettingsManualHint
        alert.addButton(withTitle: "好")
        alert.runModal()
    }
}
