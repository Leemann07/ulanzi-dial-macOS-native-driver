import AppKit
import Combine
import CoreServices
import ServiceManagement
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let background = CommandLine.arguments.contains("--background")
    private let preview = CommandLine.arguments.contains("--preview")
    private lazy var model = DialModel(preview: preview)
    private var settingsWindow: NSWindow?
    private var observations: Set<AnyCancellable> = []
    private var presetEditBroker: PresetEditBroker?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let event = NSAppleEventManager.shared().currentAppleEvent
        let startedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        let legacyBackgroundLaunch = event == nil && SMAppService.mainApp.status == .enabled
        let requestedSettings = CommandLine.arguments.contains("--show-settings")
        if !preview && !requestedSettings && (background || startedAtLogin || legacyBackgroundLaunch) {
            model.start(inBackground: true) { NSApp.terminate(nil) }
            return
        }
        makeMainMenu()
        model.$appIconChoice.sink { choice in NSApp.applicationIconImage = choice.image }
            .store(in: &observations)
        model.start()
        if !preview {
            do { presetEditBroker = try PresetEditBroker(model: model) }
            catch { model.driverError = error.localizedDescription }
        }
        showSettings()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        presetEditBroker?.stop()
        model.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.deferTerminationForDriverRestart {
            sender.reply(toApplicationShouldTerminate: true)
        } ? .terminateLater : .terminateNow
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model.refreshAfterSettingsChange()
    }

    func applicationDidChangeOcclusionState(_ notification: Notification) {
        model.setSettingsVisible(NSApp.occlusionState.contains(.visible))
    }

    func applicationDidResignActive(_ notification: Notification) {
        model.history.finishCoalescing()
    }

    func windowWillClose(_ notification: Notification) {
        model.history.finishCoalescing()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        model.setSettingsWindowIsKey(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        model.setSettingsWindowIsKey(false)
    }

    @objc private func showSettings() {
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView(model: model))
            controller.sizingOptions = [.minSize]
            let window = NSWindow(contentViewController: controller)
            window.title = String(localized: "Dial OSS Settings")
            window.identifier = SettingsView.windowIdentifier
            window.setContentSize(NSSize(width: 990, height: 690))
            window.contentMinSize = NSSize(width: 880, height: 610)
            window.isReleasedWhenClosed = false
            window.tabbingMode = .disallowed
            window.delegate = self
            window.center()
            if !preview { window.setFrameAutosaveName("DialOSSSettings") }
            settingsWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        settingsWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        model.refreshAfterSettingsChange()
    }

    @objc private func showDriverSettings() {
        guard canShowDriverSettings else { return }
        showSettings()
        model.showsDriverSettings = true
    }

    private var canShowDriverSettings: Bool {
        !model.showsAccessibilitySetup && (settingsWindow?.attachedSheet == nil || model.showsDriverSettings)
    }

    private func makeMainMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: String(localized: "About Dial OSS"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: String(localized: "Settings…"), action: #selector(showDriverSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: String(localized: "Quit Dial OSS"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        menu.addItem(appItem)

        let edit = NSMenu(title: String(localized: "Edit"))
        let undo = edit.addItem(withTitle: String(localized: "Undo"), action: #selector(undoChange), keyEquivalent: "z")
        undo.target = self
        let redo = edit.addItem(withTitle: String(localized: "Redo"), action: #selector(redoChange), keyEquivalent: "z")
        redo.target = self
        redo.keyEquivalentModifierMask = [.shift, .command]
        edit.addItem(.separator())
        edit.addItem(withTitle: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem()
        editItem.submenu = edit
        menu.addItem(editItem)

        let windows = NSMenu(title: String(localized: "Window"))
        windows.addItem(withTitle: String(localized: "Close Settings"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let windowItem = NSMenuItem()
        windowItem.submenu = windows
        menu.addItem(windowItem)
        NSApp.windowsMenu = windows

        let help = NSMenu(title: String(localized: "Help"))
        let guide = help.addItem(withTitle: String(localized: "Dial OSS Help"), action: #selector(NSApplication.showHelp(_:)), keyEquivalent: "?")
        guide.target = NSApp
        help.addItem(.separator())
        help.addItem(withTitle: String(localized: "MCP Setup"),
                     action: #selector(showMCPSetup), keyEquivalent: "").target = self
        help.addItem(withTitle: String(localized: "Copy MCP Configuration"),
                     action: #selector(copyMCPConfiguration), keyEquivalent: "").target = self
        help.addItem(withTitle: String(localized: "Show Preset Skill in Finder"),
                     action: #selector(showPresetSkill), keyEquivalent: "").target = self
        help.addItem(withTitle: String(localized: "Agent Edit Setup"),
                     action: #selector(showAgentEditSetup), keyEquivalent: "").target = self
        let helpItem = NSMenuItem()
        helpItem.submenu = help
        menu.addItem(helpItem)
        NSApp.helpMenu = help
        NSApp.mainMenu = menu
    }

    @objc private func showMCPSetup() { AgentSetupHelp.mcp.open() }
    @objc private func showAgentEditSetup() { AgentSetupHelp.acp.open() }

    @objc private func copyMCPConfiguration() {
        guard let executable = Bundle.main.url(forAuxiliaryExecutable: "dial-oss-mcp") else {
            NSSound.beep()
            return
        }
        let configuration = ["mcpServers": ["dial-oss": ["command": executable.path]]]
        guard let data = try? JSONSerialization.data(withJSONObject: configuration, options: [.prettyPrinted, .withoutEscapingSlashes]) else {
            NSSound.beep()
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(String(decoding: data, as: UTF8.self), forType: .string)
    }

    @objc private func showPresetSkill() {
        guard let folder = Bundle.main.url(forResource: "dial-presets", withExtension: nil, subdirectory: "AgentSkills") else {
            NSSound.beep()
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    private var usesSettingsHistory: Bool {
        guard let settingsWindow, settingsWindow.isVisible else { return false }
        let window = NSApp.keyWindow ?? NSApp.mainWindow
        if model.showsDriverSettings {
            return window == nil || window === settingsWindow || window?.sheetParent === settingsWindow
        }
        return window === settingsWindow && settingsWindow.attachedSheet == nil
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(showDriverSettings) {
            return canShowDriverSettings
        }
        let isUndo = menuItem.action == #selector(undoChange)
        guard isUndo || menuItem.action == #selector(redoChange) else { return true }

        let title = isUndo ? String(localized: "Undo") : String(localized: "Redo")
        if usesSettingsHistory {
            let name = isUndo ? model.undoName : model.history.redoName
            menuItem.title = name.map { action in
                isUndo
                    ? String(localized: "Undo \(action)", comment: "Edit menu with the name of the last action.")
                    : String(localized: "Redo \(action)", comment: "Edit menu with the name of the action to repeat.")
            } ?? title
            return name != nil
        }
        let manager = NSApp.keyWindow?.firstResponder?.undoManager
        menuItem.title = (isUndo ? manager?.undoMenuItemTitle : manager?.redoMenuItemTitle) ?? title
        return (isUndo ? manager?.canUndo : manager?.canRedo) ?? false
    }

    @objc private func undoChange() { performHistory(undo: true) }
    @objc private func redoChange() { performHistory(undo: false) }

    private func performHistory(undo: Bool) {
        if usesSettingsHistory {
            do {
                if undo { try model.undo() } else { try model.history.redo() }
            } catch {
                model.driverError = error.localizedDescription
            }
        } else if let manager = NSApp.keyWindow?.firstResponder?.undoManager {
            if undo && manager.canUndo { manager.undo() }
            if !undo && manager.canRedo { manager.redo() }
        }
    }
}
