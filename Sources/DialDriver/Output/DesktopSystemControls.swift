import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.hidsystem

@MainActor
enum DesktopSystemControls {
    struct KeyboardShortcut {
        let keyCode: CGKeyCode
        let flags: CGEventFlags

        init(_ keyCode: Int, _ flags: CGEventFlags) {
            self.keyCode = CGKeyCode(keyCode)
            self.flags = flags
        }

        func events(source: CGEventSource?, heldFlags: CGEventFlags = []) -> [CGEvent]? {
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
                  let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return nil }
            down.flags = flags
            up.flags = flags

            // The app switcher confirms the selection when Command is released.
            guard keyCode == CGKeyCode(kVK_Tab), flags == .maskCommand, !heldFlags.contains(.maskCommand) else {
                return [down, up]
            }
            let commandKey = CGKeyCode(kVK_Command)
            guard let commandDown = CGEvent(keyboardEventSource: source, virtualKey: commandKey, keyDown: true),
                  let commandUp = CGEvent(keyboardEventSource: source, virtualKey: commandKey, keyDown: false) else {
                return nil
            }
            let leftCommand = CGEventFlags(rawValue: UInt64(NX_DEVICELCMDKEYMASK))
            commandDown.type = .flagsChanged
            commandDown.flags = heldFlags.union([.maskCommand, leftCommand])
            down.flags.formUnion(leftCommand)
            up.flags.formUnion(leftCommand)
            commandUp.type = .flagsChanged
            commandUp.flags = heldFlags
            return [commandDown, down, up, commandUp]
        }
    }

    static func perform(_ action: SystemCommand) {
        switch action {
        case .missionControl: openMissionControl(mode: "0")
        case .showDesktop: openMissionControl(mode: "1")
        case .appExpose: openMissionControl(mode: "2")
        case .notificationCenter: toggleNotificationCenter()
        case .stageManager: toggleStageManager()
        default:
            if let shortcut = keyboardShortcut(for: action) { post(shortcut) }
        }
    }

    static func keyboardShortcut(for action: SystemCommand) -> KeyboardShortcut? {
        switch action {
        case .spaceLeft: .init(kVK_LeftArrow, .maskControl)
        case .spaceRight: .init(kVK_RightArrow, .maskControl)
        case .switchApp: .init(kVK_Tab, .maskCommand)
        case .nextWindow: .init(kVK_ANSI_Grave, .maskCommand)
        case .previousWindow: .init(kVK_ANSI_Grave, [.maskCommand, .maskShift])
        case .toggleFullScreen: .init(kVK_ANSI_F, [.maskControl, .maskCommand])
        case .minimizeWindow: .init(kVK_ANSI_M, .maskCommand)
        case .minimizeAllWindows: .init(kVK_ANSI_M, [.maskAlternate, .maskCommand])
        case .hideApplication: .init(kVK_ANSI_H, .maskCommand)
        case .hideOtherApplications: .init(kVK_ANSI_H, [.maskAlternate, .maskCommand])
        case .toggleDock: .init(kVK_ANSI_D, [.maskAlternate, .maskCommand])
        case .fillWindow: .init(kVK_ANSI_F, [.maskSecondaryFn, .maskControl])
        case .centerWindow: .init(kVK_ANSI_C, [.maskSecondaryFn, .maskControl])
        case .tileWindowLeft: .init(kVK_LeftArrow, [.maskSecondaryFn, .maskControl])
        case .tileWindowRight: .init(kVK_RightArrow, [.maskSecondaryFn, .maskControl])
        case .tileWindowTop: .init(kVK_UpArrow, [.maskSecondaryFn, .maskControl])
        case .tileWindowBottom: .init(kVK_DownArrow, [.maskSecondaryFn, .maskControl])
        case .restoreWindowSize: .init(kVK_ANSI_R, [.maskSecondaryFn, .maskControl])
        case .arrangeWindowsLeftRight: .init(kVK_LeftArrow, [.maskSecondaryFn, .maskControl, .maskShift])
        case .arrangeWindowsRightLeft: .init(kVK_RightArrow, [.maskSecondaryFn, .maskControl, .maskShift])
        case .arrangeWindowsTopBottom: .init(kVK_UpArrow, [.maskSecondaryFn, .maskControl, .maskShift])
        case .arrangeWindowsBottomTop: .init(kVK_DownArrow, [.maskSecondaryFn, .maskControl, .maskShift])
        case .spotlight: .init(kVK_Space, .maskCommand)
        case .finderSearch: .init(kVK_Space, [.maskAlternate, .maskCommand])
        case .controlCenter: .init(kVK_ANSI_C, .maskSecondaryFn)
        case .showApps: .init(kVK_ANSI_A, [.maskSecondaryFn, .maskShift])
        case .characterViewer: .init(kVK_Space, [.maskControl, .maskCommand])
        case .screenshotOptions: .init(kVK_ANSI_5, [.maskShift, .maskCommand])
        case .captureScreen: .init(kVK_ANSI_3, [.maskShift, .maskCommand])
        case .captureSelection: .init(kVK_ANSI_4, [.maskShift, .maskCommand])
        case .forceQuitDialog: .init(kVK_Escape, [.maskAlternate, .maskCommand])
        case .quickNote: .init(kVK_ANSI_Q, .maskSecondaryFn)
        case .accessibilityShortcuts: .init(kVK_F5, [.maskAlternate, .maskCommand])
        case .focusMenuBar: .init(kVK_F2, .maskControl)
        case .focusDock: .init(kVK_F3, .maskControl)
        case .focusStatusMenu: .init(kVK_F8, .maskControl)
        case .previousInputSource: .init(kVK_Space, .maskControl)
        case .nextInputSource: .init(kVK_Space, [.maskControl, .maskAlternate])
        case .brightnessUp, .brightnessDown, .eject, .appExpose, .showDesktop, .missionControl, .notificationCenter,
             .stageManager, .lockComputer, .logOut, .switchUser, .sleep, .restart, .shutDown, .energyMode:
            nil
        }
    }

    private static func openMissionControl(mode: String) {
        // All three modes are implemented by macOS's Mission Control launcher.
        let app = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        configuration.promptsUserIfNeeded = false
        configuration.arguments = [mode]
        NSWorkspace.shared.openApplication(at: app, configuration: configuration)
    }

    private static func toggleNotificationCenter() {
        if AXIsProcessTrusted(), pressClockMenuItem() { return }

        // macOS's built-in Fn–N command also works when the clock is hidden.
        post(.init(kVK_ANSI_N, .maskSecondaryFn))
    }

    private static func post(_ shortcut: KeyboardShortcut) {
        guard CGPreflightPostEventAccess(),
              let source = CGEventSource(stateID: .hidSystemState),
              let events = shortcut.events(source: source, heldFlags: CGEventSource.flagsState(.combinedSessionState)) else {
            return
        }
        for event in events { event.post(tap: .cghidEventTap) }
    }

    private static func pressClockMenuItem() -> Bool {
        // MenuBarAgent hosts the clock on newer macOS versions.
        for bundleID in ["com.apple.MenuBarAgent", "com.apple.controlcenter"] {
            guard let process = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { continue }
            let app = AXUIElementCreateApplication(process.processIdentifier)
            _ = AXUIElementSetMessagingTimeout(app, 0.25)
            guard let menu = attribute(app, "AXExtrasMenuBar"),
                  CFGetTypeID(menu) == AXUIElementGetTypeID(),
                  let items = attribute(menu as! AXUIElement, kAXChildrenAttribute) as? [AXUIElement],
                  let clock = items.first(where: {
                      attribute($0, kAXIdentifierAttribute) as? String == "com.apple.menuextra.clock"
                  }) else { continue }
            let status = AXUIElementPerformAction(clock, kAXPressAction as CFString)
            // A timeout can be reported after the press was delivered.
            if status == .success || status == .cannotComplete { return true }
        }
        return false
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    private static func toggleStageManager() {
        // WindowManager watches this per-user preference for the native toggle.
        let domain = "com.apple.WindowManager" as CFString
        let key = "GloballyEnabled" as CFString
        guard !CFPreferencesAppValueIsForced(key, domain),
              CFPreferencesAppSynchronize(domain) else { return }
        let enabled = CFPreferencesCopyAppValue(key, domain) as? Bool ?? false
        CFPreferencesSetAppValue(key, enabled ? kCFBooleanFalse : kCFBooleanTrue, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
