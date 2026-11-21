import AppKit
import ApplicationServices
import CoreGraphics

/// 粘贴链路的统一结果模型：调用方按结果给出明确反馈，而不是只有一个 Bool。
enum PasteOutcome: Equatable {
    case pasted
    case copiedNoAccessibility
    case copiedEventFailed
    case copiedTargetNotActive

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
        }
    }
}

enum PasteService {
    /// 把文本写进剪贴板并尝试自动粘贴。
    /// - Parameter activateTarget: 需要先把键盘焦点还给的目标 App（面板曾成为 key 时传入）。
    /// - Returns: 统一的结果模型。
    @discardableResult
    static func perform(_ text: String, activateTarget: NSRunningApplication? = nil) -> PasteOutcome {
        let pasteboard = NSPasteboard.general
        let snapshot = snapshotItems(from: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let writtenChangeCount = pasteboard.changeCount

        // 只在“自动粘贴已发出”时才恢复原剪贴板；仅复制 / 事件失败时保留文本，方便手动 ⌘V。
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

        // 没有辅助功能权限时，CGEvent 会静默失败，直接降级为“仅复制”。
        guard Permissions.isAccessibilityTrusted else {
            return .copiedNoAccessibility
        }

        if let target = activateTarget {
            guard target.activate(options: []) else {
                return .copiedTargetNotActive
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                _ = postCommandV()
                scheduleRestore()
            }
        } else {
            guard postCommandV() else {
                return .copiedEventFailed
            }
            scheduleRestore()
        }
        return .pasted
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
