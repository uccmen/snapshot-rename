import Carbon.HIToolbox

@MainActor
final class Shortcuts {
    enum Action: UInt32 {
        case screenshot = 1
        case captureMenu = 2
    }

    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var perform: ((Action) -> Void)?
    private static let signature: OSType = 0x534E4150

    func register(useNativeShortcuts: Bool, perform: @escaping (Action) -> Void) -> String? {
        unregister()
        self.perform = perform

        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let status = InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, let action = Action(rawValue: id.id) else {
                return OSStatus(eventNotHandledErr)
            }
            let shortcuts = Unmanaged<Shortcuts>.fromOpaque(context).takeUnretainedValue()
            return MainActor.assumeIsolated {
                guard id.signature == Shortcuts.signature else { return OSStatus(eventNotHandledErr) }
                shortcuts.perform?(action)
                return noErr
            }
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard status == noErr else { return "Global shortcuts could not be registered. Use the menu bar." }

        let standard = UInt32(cmdKey | shiftKey)
        let alternate = standard | UInt32(optionKey)
        let screenshot = !useNativeShortcuts && register(key: UInt32(kVK_ANSI_4), modifiers: standard, action: .screenshot)
        let menu = !useNativeShortcuts && register(key: UInt32(kVK_ANSI_5), modifiers: standard, action: .captureMenu)
        let alternateScreenshot = register(key: UInt32(kVK_ANSI_4), modifiers: alternate, action: .screenshot)
        let alternateMenu = register(key: UInt32(kVK_ANSI_5), modifiers: alternate, action: .captureMenu)

        if useNativeShortcuts {
            return alternateScreenshot && alternateMenu ? nil : "Some alternate shortcuts are unavailable. Use the menu bar."
        }
        if screenshot && menu { return nil }
        if alternateScreenshot && alternateMenu {
            return "macOS shortcuts are in use. Try ⌥⇧⌘4 and ⌥⇧⌘5."
        }
        return "Some shortcuts are in use. To free them, change macOS Screenshot shortcuts in System Settings."
    }

    func unregister() {
        for key in keys { UnregisterEventHotKey(key) }
        keys.removeAll()
        if let handler { RemoveEventHandler(handler) }
        handler = nil
        perform = nil
    }

    private func register(key: UInt32, modifiers: UInt32, action: Action) -> Bool {
        var reference: EventHotKeyRef?
        let id = EventHotKeyID(signature: Self.signature, id: action.rawValue)
        let status = RegisterEventHotKey(key, modifiers, id, GetApplicationEventTarget(), 0, &reference)
        guard status == noErr, let reference else { return false }
        keys.append(reference)
        return true
    }
}
