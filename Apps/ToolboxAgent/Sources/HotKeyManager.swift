import AppKit
import Carbon.HIToolbox

/// Carbon 全局热键：无需辅助功能权限，系统级注册。
final class HotKeyManager {
    static let commandShift = UInt32(cmdKey | shiftKey)

    var onFire: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    @discardableResult
    func register(keyCode: UInt32, carbonModifiers: UInt32) -> OSStatus {
        unregister()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let context = Unmanaged.passUnretained(self).toOpaque()

        let handlerStatus = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData -> OSStatus in
                guard let userData else { return OSStatus(eventNotHandledErr) }
                let manager = Unmanaged<HotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async {
                    manager.onFire?()
                }
                return noErr
            },
            1,
            &eventSpec,
            context,
            &handlerRef
        )
        guard handlerStatus == noErr, handlerRef != nil else {
            // 事件处理器没装上就不要继续注册热键，否则会“显示注册成功但热键无效”。
            handlerRef = nil
            return handlerStatus == noErr ? OSStatus(paramErr) : handlerStatus
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x5442_4F58), id: 1) // 'TBOX'
        let status = RegisterEventHotKey(
            keyCode,
            carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            OptionBits(kEventHotKeyNoOptions),
            &hotKeyRef
        )
        guard status == noErr, hotKeyRef != nil else {
            // 注册热键失败：回滚已安装的事件处理器，避免留下悬空回调。
            if let hotKeyRef {
                UnregisterEventHotKey(hotKeyRef)
            }
            if let handlerRef {
                RemoveEventHandler(handlerRef)
            }
            hotKeyRef = nil
            handlerRef = nil
            return status == noErr ? OSStatus(paramErr) : status
        }
        return noErr
    }

    func unregister() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let handlerRef {
            RemoveEventHandler(handlerRef)
        }
        hotKeyRef = nil
        handlerRef = nil
    }

    deinit {
        unregister()
    }
}
