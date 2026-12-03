import AppKit
import Carbon.HIToolbox

/// System-wide keyboard shortcuts that work while another app is in front.
final class GlobalHotKeys {
    static let shared = GlobalHotKeys()
    static let enabledKey = "globalShortcuts"

    private var actions: [UInt32: () -> Void] = [:]
    private var registrations: [EventHotKeyRef] = []
    private var handlerInstalled = false

    /// Registers Control-Option-`key`. `keyCode` is a virtual key code such as `kVK_ANSI_C`.
    func register(id: UInt32, keyCode: Int, action: @escaping () -> Void) {
        installHandler()
        actions[id] = action
        var reference: EventHotKeyRef?
        let hotKey = EventHotKeyID(signature: OSType(0x4F43_4D50), id: id) // 'OCMP'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(controlKey | optionKey), hotKey, GetApplicationEventTarget(), 0, &reference)
        if status == noErr, let reference { registrations.append(reference) }
    }

    func unregisterAll() {
        registrations.forEach { UnregisterEventHotKey($0) }
        registrations = []
        actions = [:]
    }

    private func fire(_ id: UInt32) { actions[id]?() }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKey = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &hotKey)
            let id = hotKey.id
            Task { @MainActor in GlobalHotKeys.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }
}
