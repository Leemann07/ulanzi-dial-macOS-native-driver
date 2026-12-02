import AppKit
import Carbon.HIToolbox

final class SettingsHotKey {
    private static let signature: OSType = 0x446c4f53 // DlOS

    var onPress: (() -> Void)?
    private var handler: EventHandlerRef?
    private var registration: EventHotKeyRef?
    private var currentID: UInt32 = 0
    private var keyCode: UInt16?
    private var flags: UInt32?

    deinit { unregister() }

    func register(_ shortcut: Shortcut) throws {
        let flags = Self.carbonFlags(for: shortcut.modifiers)
        guard flags & UInt32(cmdKey | controlKey | optionKey) != 0 else { throw Failure.modifierRequired }
        if let keyCode, keyCode == shortcut.keyCode, self.flags == flags, registration != nil { return }

        let target = GetApplicationEventTarget()
        if handler == nil {
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            let status = InstallEventHandler(target, Self.handleEvent, 1, &event,
                                             Unmanaged.passUnretained(self).toOpaque(), &handler)
            guard status == noErr else { throw Failure.registrationFailed(status) }
        }

        let nextID = currentID &+ 1
        var newRegistration: EventHotKeyRef?
        let keyID = EventHotKeyID(signature: Self.signature, id: nextID)
        let status = RegisterEventHotKey(UInt32(shortcut.keyCode), flags, keyID, target,
                                         UInt32(kEventHotKeyExclusive), &newRegistration)
        guard status == noErr, let newRegistration else { throw Failure.registrationFailed(status) }

        if let registration { UnregisterEventHotKey(registration) }
        registration = newRegistration
        currentID = nextID
        keyCode = shortcut.keyCode
        self.flags = flags
    }

    func unregister() {
        if let registration { UnregisterEventHotKey(registration) }
        if let handler { RemoveEventHandler(handler) }
        registration = nil
        handler = nil
    }

    private static let handleEvent: EventHandlerUPP = { _, event, context in
        guard let event, let context else { return OSStatus(eventNotHandledErr) }
        let owner = Unmanaged<SettingsHotKey>.fromOpaque(context).takeUnretainedValue()
        var identifier = EventHotKeyID()
        let result = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier)
        guard result == noErr, identifier.signature == signature, identifier.id == owner.currentID else {
            return OSStatus(eventNotHandledErr)
        }
        DispatchQueue.main.async { [weak owner] in owner?.onPress?() }
        return noErr
    }

    private static func carbonFlags(for modifiers: UInt64) -> UInt32 {
        let eventFlags = CGEventFlags(rawValue: modifiers)
        var flags: UInt32 = 0
        if eventFlags.contains(.maskCommand) { flags |= UInt32(cmdKey) }
        if eventFlags.contains(.maskAlternate) { flags |= UInt32(optionKey) }
        if eventFlags.contains(.maskControl) { flags |= UInt32(controlKey) }
        if eventFlags.contains(.maskShift) { flags |= UInt32(shiftKey) }
        return flags
    }

    private enum Failure: LocalizedError {
        case modifierRequired
        case registrationFailed(OSStatus)

        var errorDescription: String? {
            switch self {
            case .modifierRequired:
                String(localized: "Include Command, Control, or Option in the shortcut.")
            case .registrationFailed(let status):
                if status == eventHotKeyExistsErr { String(localized: "This shortcut is already in use. Choose another one.") }
                else { String(localized: "The settings shortcut could not be registered (\(status)).") }
            }
        }
    }
}
