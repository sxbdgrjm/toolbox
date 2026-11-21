import AppKit
import ApplicationServices
import Carbon
import CoreGraphics

/// 粘贴链路的统一结果模型：调用方按结果给出明确反馈，而不是只有一个 Bool。
enum PasteOutcome: Equatable {
    case pasted
    case copiedNoAccessibility
    case copiedEventFailed
    case copiedTargetNotActive
    case copiedSecureInput

    var isPasted: Bool { self == .pasted }

    var statusText: String {
        switch self {
        case .pasted:
            return "已粘贴"
        case .copiedNoAccessibility:
            return "已复制 · 授权辅助功能后可直接粘贴"
        case .copiedEventFailed:
            return "已复制 · 自动粘贴失败，请手动 ⌘V"
        case .copiedTargetNotActive:
            return "已复制 · 目标应用未激活，请手动 ⌘V"
        case .copiedSecureInput:
            return "已复制 · 安全输入状态下请手动 ⌘V"
        }
    }
}

enum PasteService {
    /// 把文本写进剪贴板并尝试自动粘贴；结果异步回调（需要等待目标 App 激活）。
    static func perform(
        _ text: String,
        activateTarget: NSRunningApplication? = nil,
        completion: @escaping (PasteOutcome) -> Void
    ) {
        let pasteboard = NSPasteboard.general
        let snapshot = snapshotItems(from: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let writtenChangeCount = pasteboard.changeCount

        // 只在“自动粘贴已发出”时才恢复原剪贴板；仅复制 / 失败时保留文本，方便手动 ⌘V。
        func scheduleRestore() {
            // 慢应用（VS Code / 大型 Electron）读取剪贴板可能晚于 0.45s，
            // 太早恢复会导致粘到旧内容；这里留 1.5s 窗口。
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard pasteboard.changeCount == writtenChangeCount else { return }
                pasteboard.clearContents()
                if !snapshot.isEmpty {
                    pasteboard.writeObjects(snapshot)
                }
            }
        }

        // 安全输入（密码框）下系统会丢弃合成事件，直接保留剪贴板让用户手动粘贴。
        guard !IsSecureEventInputEnabled() else {
            completion(.copiedSecureInput)
            return
        }

        // 没有辅助功能权限时，CGEvent 会静默失败，直接降级为“仅复制”。
        guard Permissions.isAccessibilityTrusted else {
            completion(.copiedNoAccessibility)
            return
        }

        if let target = activateTarget {
            guard target.activate(options: []) else {
                completion(.copiedTargetNotActive)
                return
            }
            waitUntilActive(target) { active in
                guard active else {
                    completion(.copiedTargetNotActive)
                    return
                }
                guard postCommandV() else {
                    completion(.copiedEventFailed)
                    return
                }
                scheduleRestore()
                completion(.pasted)
            }
        } else {
            guard postCommandV() else {
                completion(.copiedEventFailed)
                return
            }
            scheduleRestore()
            completion(.pasted)
        }
    }

    /// 等待目标 App 真正成为前台（最多 0.6s），避免固定 delay 在慢应用上落到旧前台。
    private static func waitUntilActive(
        _ target: NSRunningApplication,
        timeout: TimeInterval = 0.6,
        completion: @escaping (Bool) -> Void
    ) {
        if target.isActive {
            completion(true)
            return
        }

        var finished = false
        var observer: NSObjectProtocol?

        func finish(_ active: Bool) {
            guard !finished else { return }
            finished = true
            if let observer {
                NSWorkspace.shared.notificationCenter.removeObserver(observer)
            }
            completion(active)
        }

        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            if app.processIdentifier == target.processIdentifier {
                finish(true)
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) {
            finish(target.isActive)
        }
    }

    private static func snapshotItems(from pasteboard: NSPasteboard) -> [NSPasteboardItem] {
        (pasteboard.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) {
                    copy.setData(data, forType: type)
                }
            }
            return copy
        }
    }

    @discardableResult
    private static func postCommandV() -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true), // 9 = V
            let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        else { return false }

        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}
