import Carbon.HIToolbox
import AppKit

/// Carbon 全局快捷键。CLT 环境下这是唯一不需要辅助功能权限的做法。
final class HotKey {
    private var ref: EventHotKeyRef?
    private static nonisolated(unsafe) var handler: (() -> Void)?

    init(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        HotKey.handler = handler
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                 eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            HotKey.handler?(); return noErr
        }, 1, &spec, nil, nil)

        let id = EventHotKeyID(signature: OSType(0x4D51_4244), id: 1)   // 'MQBD'
        RegisterEventHotKey(keyCode, modifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    deinit { if let r = ref { UnregisterEventHotKey(r) } }
}
