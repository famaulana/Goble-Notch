import AppKit
import Carbon.HIToolbox

/// System-wide hotkey via Carbon RegisterEventHotKey: no Accessibility permission needed,
/// zero cost until pressed.
@MainActor
final class GlobalHotkey {
    private var ref: EventHotKeyRef?
    private static var handlerRef: EventHandlerRef?
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private let id: UInt32

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags, action: @escaping () -> Void) {
        id = Self.nextID
        Self.nextID += 1
        Self.actions[id] = action

        Self.installHandlerOnce()

        let hotKeyID = EventHotKeyID(signature: OSType(0x504F5042), id: id) // 'POPB'
        RegisterEventHotKey(keyCode, Self.carbonFlags(modifiers), hotKeyID, GetApplicationEventTarget(), 0, &ref)
    }

    /// Call before dropping the hotkey (the app keeps it for its whole lifetime today).
    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
        Self.actions[id] = nil
    }

    /// One Carbon handler for every hotkey; it dispatches by hotkey id (two handlers would fire twice).
    private static func installHandlerOnce() {
        guard handlerRef == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { MainActor.assumeIsolated { GlobalHotkey.actions[id]?() } }
            return noErr
        }, 1, &spec, nil, &handlerRef)
    }

    private static func carbonFlags(_ m: NSEvent.ModifierFlags) -> UInt32 {
        var f: UInt32 = 0
        if m.contains(.command) { f |= UInt32(cmdKey) }
        if m.contains(.option) { f |= UInt32(optionKey) }
        if m.contains(.control) { f |= UInt32(controlKey) }
        if m.contains(.shift) { f |= UInt32(shiftKey) }
        return f
    }
}
