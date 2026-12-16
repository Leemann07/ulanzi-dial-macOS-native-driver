import AppKit
import Carbon.HIToolbox
import CoreGraphics
import IOKit.hidsystem

@MainActor
final class ActionOutput {
    private let source = CGEventSource(stateID: .privateState)
    private let hidSource = CGEventSource(stateID: .hidSystemState)
    private struct HeldKey: Equatable {
        let code: UInt16
        let flags: CGEventFlags
        let pid: pid_t
    }

    private enum HeldShortcutInput: Hashable {
        case button(D100HControl)
        case virtualShuttle
    }

    var onHoldChange: (() -> Void)?
    var hasHeldOutput: Bool {
        !heldKeys.isEmpty || !modifierHolds.isEmpty || !virtualShuttleModifiers.isEmpty || !lockedClicks.isEmpty
    }

    private var heldKeys: [HeldShortcutInput: HeldKey] = [:] { didSet { onHoldChange?() } }
    private var modifierHolds: [D100HControl: KeyboardModifiers] = [:] { didSet { onHoldChange?() } }
    private var virtualShuttleModifiers: KeyboardModifiers = [] { didSet { onHoldChange?() } }
    private var lockedClicks: [MouseClick: KeyboardModifiers] = [:] { didSet { onHoldChange?() } }

    private static let modifierKeys: [(flag: CGEventFlags, key: CGKeyCode, sides: UInt64, left: UInt64)] = [
        (.maskControl, CGKeyCode(kVK_Control), UInt64(NX_DEVICELCTLKEYMASK | NX_DEVICERCTLKEYMASK), UInt64(NX_DEVICELCTLKEYMASK)),
        (.maskAlternate, CGKeyCode(kVK_Option), UInt64(NX_DEVICELALTKEYMASK | NX_DEVICERALTKEYMASK), UInt64(NX_DEVICELALTKEYMASK)),
        (.maskShift, CGKeyCode(kVK_Shift), UInt64(NX_DEVICELSHIFTKEYMASK | NX_DEVICERSHIFTKEYMASK), UInt64(NX_DEVICELSHIFTKEYMASK)),
        (.maskCommand, CGKeyCode(kVK_Command), UInt64(NX_DEVICELCMDKEYMASK | NX_DEVICERCMDKEYMASK), UInt64(NX_DEVICELCMDKEYMASK))
    ]

    private var heldFlags: CGEventFlags {
        modifierHolds.values.reduce(into: virtualShuttleModifiers.flags) { $0.formUnion($1.flags) }
    }

    func perform(_ action: DialAction, targetPID: pid_t? = nil) {
        switch action {
        case .openApp(let target):
            if let url = target?.location {
                NSWorkspace.shared.openApplication(at: url, configuration: .init(), completionHandler: nil)
            }
            return
        case .openWebsite(let address):
            if let url = DialAction.websiteURL(from: address) { NSWorkspace.shared.open(url) }
            return
        case .media(let key) where key.category == .audio:
            if !SystemAudio.perform(key), CGPreflightPostEventAccess() { sendMedia(key) }
            return
        case .system(.energyMode):
            EnergySystemControls.openSettings()
            return
        default:
            break
        }
        guard AXIsProcessTrusted() else { return }

        switch action {
        case .none, .shortcutDraft, .openApp, .openWebsite, .smoothScroll, .switchProfile, .macro:
            break
        case .modifierHold(let modifiers):
            let previous = heldFlags
            let next = previous.union(modifiers.flags)
            changeModifiers(from: previous, to: next)
            changeModifiers(from: next, to: previous)
        case .shortcut(let shortcut):
            let flags = shortcut.flags.union(heldFlags)
            let pid = targetPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
            let held = heldKeys.values.contains { $0.code == shortcut.keyCode && $0.pid == pid }
            sendKey(shortcut.keyCode, pressed: true, flags: flags, targetPID: targetPID, autorepeat: held)
            if !held { sendKey(shortcut.keyCode, pressed: false, flags: flags, targetPID: targetPID) }
        case .scroll(let direction, let lines, let modifiers):
            sendScroll(direction, amount: min(max(lines, 1), 200), units: .line, modifiers: modifiers ?? [])
        case .mouse(let click, let modifiers):
            let modifiers = modifiers ?? []
            if click.isLock {
                if let lockedModifiers = lockedClicks[click] {
                    if sendMouse(click, pressed: false, modifiers: lockedModifiers) {
                        lockedClicks.removeValue(forKey: click)
                    }
                } else if sendMouse(click, pressed: true, modifiers: modifiers) {
                    lockedClicks[click] = modifiers
                }
            } else if !lockedClicks.keys.contains(where: { $0.button == click.button }) {
                for count in 1...click.count {
                    sendMouse(click, pressed: true, count: count, modifiers: modifiers)
                    sendMouse(click, pressed: false, count: count, modifiers: modifiers)
                }
            }
        case .media(let key):
            sendMedia(key)
        case .system(let command):
            sendSystem(command)
        case .text(let text):
            sendText(text, targetPID: targetPID)
        }
    }

    func beginShortcut(_ shortcut: Shortcut, on control: D100HControl, pid: pid_t) {
        beginShortcut(shortcut, on: .button(control), pid: pid)
    }

    func beginVirtualShuttleShortcut(_ shortcut: Shortcut, pid: pid_t) {
        beginShortcut(shortcut, on: .virtualShuttle, pid: pid)
    }

    private func beginShortcut(_ shortcut: Shortcut, on input: HeldShortcutInput, pid: pid_t) {
        guard AXIsProcessTrusted(), heldKeys[input] == nil else { return }
        let held = HeldKey(code: shortcut.keyCode, flags: shortcut.flags, pid: pid)
        if !heldKeys.values.contains(held) {
            let repeatKey = heldKeys.values.contains { $0.code == held.code && $0.pid == pid }
            sendKey(held.code, pressed: true, flags: held.flags.union(heldFlags), autorepeat: repeatKey)
        }
        heldKeys[input] = held
    }

    func endShortcut(on control: D100HControl) {
        endShortcut(on: .button(control))
    }

    func endVirtualShuttleShortcut() {
        endShortcut(on: .virtualShuttle)
    }

    private func endShortcut(on input: HeldShortcutInput) {
        guard let held = heldKeys.removeValue(forKey: input),
              !heldKeys.values.contains(where: { $0.code == held.code && $0.pid == held.pid }) else { return }
        let frontmost = NSWorkspace.shared.frontmostApplication?.processIdentifier
        sendKey(held.code, pressed: false, flags: held.flags.union(heldFlags),
                targetPID: frontmost == held.pid ? nil : held.pid)
    }

    func setModifiers(_ modifiers: KeyboardModifiers, on control: D100HControl) {
        let previous = heldFlags
        modifierHolds[control] = modifiers.isEmpty ? nil : modifiers
        changeModifiers(from: previous, to: heldFlags)
    }

    func setVirtualShuttleModifiers(_ modifiers: KeyboardModifiers) {
        guard modifiers != virtualShuttleModifiers else { return }
        let previous = heldFlags
        virtualShuttleModifiers = modifiers
        changeModifiers(from: previous, to: heldFlags)
    }

    func cancelHeldOutput() {
        for input in Array(heldKeys.keys) { endShortcut(on: input) }
        for (click, modifiers) in lockedClicks { sendMouse(click, pressed: false, modifiers: modifiers) }
        lockedClicks.removeAll()
        let previous = heldFlags
        modifierHolds.removeAll()
        virtualShuttleModifiers = []
        changeModifiers(from: previous, to: [])
    }

    func sendKey(_ key: UInt16, pressed: Bool, flags: CGEventFlags,
                 targetPID: pid_t? = nil, autorepeat: Bool = false) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: pressed) else { return }
        event.flags = flags
        if autorepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        post(event, targetPID: targetPID)
    }

    func sendSmoothScroll(_ direction: ScrollDirection, pixels: Int, modifiers: KeyboardModifiers) {
        guard pixels > 0, AXIsProcessTrusted() else { return }
        sendScroll(direction, amount: pixels, units: .pixel, modifiers: modifiers)
    }

    private func sendScroll(_ direction: ScrollDirection, amount: Int, units: CGScrollEventUnit,
                            modifiers: KeyboardModifiers) {
        let axes = direction.axes
        let delta = Int32(clamping: amount)
        let event = CGEvent(scrollWheelEvent2Source: source, units: units, wheelCount: 2,
                            wheel1: axes.vertical * delta, wheel2: axes.horizontal * delta, wheel3: 0)
        event?.flags = pointerFlags(including: modifiers)
        event?.post(tap: .cghidEventTap)
    }

    private func pointerFlags(including modifiers: KeyboardModifiers) -> CGEventFlags {
        CGEventSource.flagsState(.hidSystemState).union(heldFlags).union(modifiers.flags)
    }

    private func changeModifiers(from previous: CGEventFlags, to next: CGEventFlags) {
        guard previous != next else { return }
        var synthetic = previous
        var hardware = CGEventSource.flagsState(.hidSystemState)
        for key in Self.modifierKeys where previous.contains(key.flag) {
            hardware.subtract(CGEventFlags(rawValue: key.left))
            if hardware.rawValue & key.sides == 0 { hardware.subtract(key.flag) }
        }
        for key in Self.modifierKeys where previous.contains(key.flag) != next.contains(key.flag) {
            let pressed = next.contains(key.flag)
            if pressed { synthetic.insert(key.flag) } else { synthetic.remove(key.flag) }
            let sides = Self.modifierKeys.reduce(UInt64(0)) { synthetic.contains($1.flag) ? $0 | $1.left : $0 }
            guard let event = CGEvent(keyboardEventSource: hidSource, virtualKey: key.key, keyDown: pressed) else { continue }
            event.type = .flagsChanged
            event.flags = hardware.union(synthetic).union(CGEventFlags(rawValue: sides))
            event.post(tap: .cghidEventTap)
        }
    }

    @discardableResult
    private func sendMouse(_ click: MouseClick, pressed: Bool, count: Int = 1,
                           modifiers: KeyboardModifiers) -> Bool {
        guard let position = CGEvent(source: nil)?.location else { return false }
        let type: CGEventType
        switch click.button {
        case 0: type = pressed ? .leftMouseDown : .leftMouseUp
        case 1: type = pressed ? .rightMouseDown : .rightMouseUp
        default: type = pressed ? .otherMouseDown : .otherMouseUp
        }
        let button = CGMouseButton(rawValue: click.button) ?? .center
        guard let event = CGEvent(mouseEventSource: hidSource, mouseType: type, mouseCursorPosition: position,
                                  mouseButton: button) else { return false }
        event.flags = pointerFlags(including: modifiers)
        event.setIntegerValueField(.mouseEventButtonNumber, value: Int64(click.button))
        event.setIntegerValueField(.mouseEventClickState, value: Int64(count))
        event.post(tap: .cghidEventTap)
        return true
    }

    private func sendText(_ text: String, targetPID: pid_t?) {
        var units: [UniChar] = []
        func flush() {
            guard !units.isEmpty else { return }
            for pressed in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: pressed) else { continue }
                event.flags = []
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                post(event, targetPID: targetPID)
            }
            units.removeAll(keepingCapacity: true)
        }
        for scalar in text.unicodeScalars {
            let next = String(scalar).utf16
            if units.count + next.count > 16 { flush() }
            units.append(contentsOf: next)
        }
        flush()
    }

    private func post(_ event: CGEvent, targetPID: pid_t?) {
        if let targetPID { event.postToPid(targetPID) } else { event.post(tap: .cghidEventTap) }
    }

    private func sendMedia(_ key: MediaKey) {
        let code: Int32
        switch key {
        case .playPause: code = NX_KEYTYPE_PLAY
        case .previous: code = NX_KEYTYPE_PREVIOUS
        case .next: code = NX_KEYTYPE_NEXT
        case .volumeDown: code = NX_KEYTYPE_SOUND_DOWN
        case .volumeUp: code = NX_KEYTYPE_SOUND_UP
        case .mute: code = NX_KEYTYPE_MUTE
        }
        sendSystemKey(code, usesAudioModifierFlags: key.category == .audio)
    }

    private func sendSystem(_ command: SystemCommand) {
        switch command {
        case .brightnessUp: sendSystemKey(NX_KEYTYPE_BRIGHTNESS_UP)
        case .brightnessDown: sendSystemKey(NX_KEYTYPE_BRIGHTNESS_DOWN)
        case .eject: sendSystemKey(NX_KEYTYPE_EJECT)
        case .lockComputer, .logOut, .switchUser, .sleep, .restart, .shutDown:
            SessionSystemControls.perform(command)
        case .energyMode: break // Handled before the Accessibility check.
        default:
            DesktopSystemControls.perform(command)
        }
    }

    private func sendSystemKey(_ code: Int32, usesAudioModifierFlags: Bool = false) {
        for state in [NX_KEYDOWN, NX_KEYUP] {
            let phase = state << 8
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero,
                                           modifierFlags: usesAudioModifierFlags ? .init(rawValue: UInt(phase)) : [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
                                           subtype: Int16(NX_SUBTYPE_AUX_CONTROL_BUTTONS),
                                           data1: Int((code << 16) | phase), data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
