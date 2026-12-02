import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import Darwin
import Foundation
import IOKit.pwr_mgt
import OSLog

@MainActor
enum SessionSystemControls {
    private static let log = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "io.github.clementmouchet.dial-oss", category: "session-controls"
    )
    static func perform(_ action: SystemCommand) {
        switch action {
        case .lockComputer:
            sendQ(with: [.maskControl, .maskCommand])
        case .logOut:
            sendQ(with: [.maskShift, .maskCommand])
        case .switchUser:
            if !showLoginWindow() { sendQ(with: [.maskControl, .maskCommand]) }
        case .sleep:
            sleepSystem()
        case .restart:
            showPowerDialog(AEEventID(kAEShowRestartDialog))
        case .shutDown:
            showPowerDialog(AEEventID(kAEShowShutdownDialog))
        default:
            return
        }
    }

    // macOS owns the Lock Screen and Log Out keyboard shortcuts. The latter
    // displays the system's confirmation before ending the session.
    private static func sendQ(with modifiers: CGEventFlags) {
        let output = ActionOutput()
        output.sendKey(UInt16(kVK_ANSI_Q), pressed: true, flags: modifiers)
        output.sendKey(UInt16(kVK_ANSI_Q), pressed: false, flags: modifiers)
    }

    private static func showLoginWindow() -> Bool {
        // Fast User Switching has no public app API. Resolve the native entry
        // point at runtime so a macOS update can't prevent the driver loading.
        let path = "/System/Library/PrivateFrameworks/login.framework/Versions/A/login"
        guard let framework = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { return false }
        defer { dlclose(framework) }
        guard let address = dlsym(framework, "SACSwitchToLoginWindow") else { return false }
        let switchToLoginWindow = unsafeBitCast(address, to: (@convention(c) () -> OSStatus).self)
        return switchToLoginWindow() == noErr
    }

    private static func sleepSystem() {
        let power = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard power != IO_OBJECT_NULL else {
            log.error("Could not open macOS Power Management.")
            return
        }
        defer { IOServiceClose(power) }
        let result = IOPMSleepSystem(power)
        if result != kIOReturnSuccess { log.error("System sleep failed with status \(result).") }
    }

    // The system-process target selects loginwindow in this login session.
    // Send the dialog event so the OS owns confirmation and saving documents.
    private static func showPowerDialog(_ eventID: AEEventID) {
        var system = ProcessSerialNumber(highLongOfPSN: 0, lowLongOfPSN: UInt32(kSystemProcess))
        var target = AEAddressDesc()
        let targetStatus = AECreateDesc(
            DescType(typeProcessSerialNumber), &system, MemoryLayout<ProcessSerialNumber>.size, &target
        )
        guard targetStatus == noErr else {
            log.error("Could not find the current system process: \(targetStatus).")
            return
        }
        defer { AEDisposeDesc(&target) }

        var event = AppleEvent()
        let eventStatus = AECreateAppleEvent(
            AEEventClass(kCoreEventClass), eventID, &target, AEReturnID(kAutoGenerateReturnID),
            AETransactionID(kAnyTransactionID), &event
        )
        guard eventStatus == noErr else {
            log.error("Could not create the system power event: \(eventStatus).")
            return
        }
        defer { AEDisposeDesc(&event) }

        let options = AESendMode(kAENoReply | kAECanInteract)
        let result = AESendMessage(&event, nil, options, kAEDefaultTimeout)
        if result != noErr { log.error("Could not show the macOS power confirmation: \(result).") }
    }
}
