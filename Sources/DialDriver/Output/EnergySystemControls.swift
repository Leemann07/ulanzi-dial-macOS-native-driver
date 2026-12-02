import AppKit
import IOKit.ps

@MainActor
enum EnergySystemControls {
    static func openSettings() {
        let workspace = NSWorkspace.shared
        let pane = hasInternalBattery()
            ? "com.apple.Battery-Settings.extension"
            : "com.apple.preferences.EnergySaverPrefPane"
        if let url = URL(string: "x-apple.systempreferences:\(pane)"), workspace.open(url) { return }
        if let settings = workspace.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            workspace.open(settings)
        }
    }

    private static func hasInternalBattery() -> Bool {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() else { return false }
        return (sources as [AnyObject]).contains { source in
            let details = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any]
            return details?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }
}
