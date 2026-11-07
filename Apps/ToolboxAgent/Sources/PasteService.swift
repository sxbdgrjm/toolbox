import AppKit
import ApplicationServices
import CoreGraphics

enum PasteService {
    /// 把文本写进剪贴板并尝试自动粘贴。
    /// - Parameter activateTarget: 需要先把键盘焦点还给的目标 App（面板曾成为 key 时传入）。
    /// - Returns: 是否成功合成 ⌘V（false 表示只完成了复制）。
    @discardableResult
    static func perform(_ text: String, activateTarget: NSRunningApplication? = nil) -> Bool {
        let pasteboard = NSPasteboard.general
        let snapshot = snapshotItems(from: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let writtenChangeCount = pasteboard.changeCount

        // 没有辅助功能权限时，CGEvent 会静默失败，直接降级为"仅复制"。
        guard Permissions.isAccessibilityTrusted else {
            return false
        }

        func sendCommandV() {
            postCommandV()
        }

        func scheduleRestore() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                guard pasteboard.changeCount == writtenChangeCount else { return }
                pasteboard.clearContents()
                if !snapshot.isEmpty {
                    pasteboard.writeObjects(snapshot)
                }
            }
        }

        if let target = activateTarget {
            target.activate(options: [])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
                sendCommandV()
                scheduleRestore()
            }
        } else {
            sendCommandV()
            scheduleRestore()
        }
        return true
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

    private static func postCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard
            let down = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: true), // 9 = V
            let up = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: false)
        else { return }

        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }
}
