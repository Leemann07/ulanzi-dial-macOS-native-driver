# Dial OSS architecture

## Settings and background driver

Dial OSS runs two user-space processes in the signed-in user’s session. **Dial OSS** opens the SwiftUI and AppKit Settings window and starts its bundled **Dial OSS Driver** when needed. The driver manages USB and Bluetooth connections, mapped actions, the menu bar icon, and the global Settings shortcut after Settings quits. When **Launch at Login** is enabled, macOS can start the driver at sign-in. [Settings app](../Sources/DialApp) · [Background driver](../Sources/DialDriver)

```mermaid
flowchart TB
    accTitle: Settings and background driver
    accDescr: Settings and the login item can start the background driver. Settings writes shared preferences and the driver loads them at startup. A local message port carries commands and status between the processes.
    settings["Dial OSS Settings<br/>SwiftUI and AppKit"]
    store[("Shared preferences<br/>Profiles, mappings, and driver options")]
    login["macOS login item<br/>When enabled"]
    driver["Dial OSS Driver<br/>Background process"]

    settings -->|Starts when needed| driver
    settings -->|Saves edits| store
    store -->|Loads at startup| driver
    settings <-->|Commands and status snapshots| driver
    login -->|Starts at sign-in| driver
```

Settings saves mappings to a shared `UserDefaults` suite and sends changes to the running driver over a local Core Foundation message port. The same connection returns status snapshots with the active connection, battery, the active profile, and control activity for the diagram and Preview. Live menu shortcut lookup uses a separate message port. [Shared settings](../Sources/DialShared/SharedDriverSettings.swift) · [Driver messaging](../Sources/DialShared/DriverIPC.swift)

The D100H stores its own standby and sleep timers. The driver reads both on connection and writes only the timer the user changes. A separate read verifies the result even if the write acknowledgement goes missing. Disconnecting discards pending requests so they cannot carry over to another dial. [Timer synchronization](../Sources/DialCore/D100HTimerSync.swift)

## From dial input to macOS action

CoreBluetooth connects to the vendor GATT service on either D100H model. On the Dual-Mode model, IOKit also receives USB HID reports. The driver prefers USB once the dial responds over the cable and resumes Bluetooth discovery after unplugging. It sends a heartbeat and routes input from one connection at a time to the same mapping logic. [Device driver](../Sources/DialCore/D100HDriver.swift) · [Device compatibility](Compatibility.md)

```mermaid
flowchart TB
    accTitle: From D100H input to macOS action
    accDescr: The dial sends Bluetooth notifications or USB HID reports. The driver uses the active connection and profile to resolve each action and performs it through Core Graphics or another macOS API. Settings can preview input while it is in the foreground.
    dial["Ulanzi D100H<br/>Buttons and dial"]
    apps["Frontmost application<br/>NSWorkspace"]
    preview["Settings<br/>Live Preview and combination recording"]

    subgraph driver["Driver process"]
        bluetooth["CoreBluetooth<br/>Vendor GATT service"]
        usb["IOKit<br/>USB HID interface"]
        active["Use one active connection"]
        decode["Decode control events"]
        profile["Resolve the active profile"]
        recognize["Resolve Virtual Shuttle, combinations,<br/>gestures, or a single control"]
        output["Dispatch the action<br/>Holds, repeats, scrolling, and macros"]
        bluetooth --> active
        usb --> active
        active --> decode --> profile --> recognize --> output
    end

    events["Core Graphics<br/>Keyboard, mouse, and scroll events"]
    other["Other macOS APIs<br/>App launches and system actions"]

    dial -->|BLE notifications| bluetooth
    dial -->|USB reports on Dual-Mode| usb
    apps --> profile
    decode -->|Settings in foreground| preview
    output --> events
    output --> other
```

The runtime selects the app’s default profile unless an active override applies. **All Applications** provides fallback mappings. The runtime gives Virtual Shuttle first use of the controls it reserves, then checks configured combinations and button gestures before falling through to individual mappings. Posting input events requires Accessibility. When Settings is in the foreground, input can light up the diagram and be used to preview Virtual Shuttle or record combinations. [Runtime](../Sources/DialDriver/Runtime/DialDriverRuntime.swift) · [Profile selection](../Sources/DialShared/ProfileSession.swift)

## Idle work and live updates

The driver starts AppKit and creates one menu bar item at launch. **When Connected** shows it while at least one device is connected. **Always** and **Never** override that rule. The same button and menu stay attached across disconnects and reconnects.

The driver remembers the last verified Bluetooth dial locally. It asks Core Bluetooth to reconnect and also checks for a replacement dial, including devices advertising only a name. Three-second scan windows start 8, 16, 30 and then 60 seconds apart. Activating Settings, waking the Mac or choosing **Reconnect** restarts fast discovery. A working USB connection stops Bluetooth discovery. The connected dial keeps its one-second heartbeat.

The driver shares repeated gesture and Virtual Shuttle tables when reading profiles and caches the current mappings. Edits keep each profile independent. Visible Settings requests snapshots on changes, up to 30 times per second during active input. It also refreshes when a highlight expires and checks every two seconds for missed notifications and Accessibility changes. Hidden Settings pauses polling while still retrying undelivered edits. Held output retains its own permission checks.

### Repeatable driver measurements

Run `python3 scripts/measure-driver.py` on macOS to sample the running driver three times for 60 seconds each. The script reports CPU as a percentage of one core, interrupt wakeups per second, physical footprint and resident memory. It never sends commands to the driver. Use `--pid` to select an isolated test process.

Keep profiles, hardware, build type and foreground app the same when comparing revisions. Measure connected and disconnected states separately with Settings closed, visible and minimised. Allow two minutes after disconnect for discovery to settle. Measure reconnect latency, first input, Virtual Shuttle transitions, application switching and USB handoff separately.

## Preset tools and approved edits

The bundled `dial-oss-mcp` process serves tools over stdio. It reads saved mappings, validates local backups, previews imports, and looks up app shortcuts using installed Help and live menus when available. Live menu lookup goes through the running driver with Accessibility access. [MCP tool reference](MCPTools.md) · [Preset tool implementation](../Sources/DialMCP/PresetTools.swift)

The Settings assistant and `dial-oss-agent` share the preset edit transaction in Settings. The assistant and ACP use the on-device Apple Intelligence planner for natural-language requests. The command-line tool can also prepare explicit JSON proposals. The agent executable talks to the Settings broker over a local Unix domain socket. Settings stages the changes for review, checks for conflicting edits on apply, and records the approved batch for Undo. [Agent edit setup](UserGuide.md#apply-approved-preset-edits) · [Edit broker](../Sources/DialApp/Application/PresetEditBroker.swift)

```mermaid
flowchart TB
    accTitle: Preset inspection and approved edits
    accDescr: MCP reads saved presets and uses the driver to look up live application menu shortcuts. The Settings assistant and agent executable request a reviewed transaction in Settings. Applying that transaction saves the mappings and updates the driver.
    settingsAI["Apple Intelligence<br/>Settings sidebar"]
    agent["dial-oss-agent<br/>ACP or command line"]
    mcp["dial-oss-mcp<br/>Preset inspection and import previews"]
    broker["Preset edit broker<br/>Settings process"]
    review["Validate and review<br/>Proposed changes"]
    store[("Shared preferences<br/>Saved mappings")]
    driver["Dial OSS Driver"]

    settingsAI --> review
    agent <-->|Local socket| broker
    broker <-->|Prepare and apply| review
    review -->|Saves after approval| store
    review -->|Updates running mappings| driver
    store -->|Reads presets| mcp
    mcp <-->|Live menu shortcut lookup| driver
```

## Project layout

| Directory | Contents |
| --- | --- |
| [`Sources/DialApp`](../Sources/DialApp) | Settings window, editors, profile imports, and edit history |
| [`Sources/DialCore`](../Sources/DialCore) | Device connection lifecycle and D100H packet handling |
| [`Sources/DialDriver`](../Sources/DialDriver) | Background runtime, menu bar, input recognition, and action output |
| [`Sources/DialShared`](../Sources/DialShared) | Mappings, profiles, backup formats, and local messaging |
| [`Sources/DialMCP`](../Sources/DialMCP) and [`Sources/DialAgent`](../Sources/DialAgent) | MCP tools, ACP server, and the explicit edit command |
| [`Resources`](../Resources) | App and driver bundle metadata, localizations, icons, and bundled skills |
| [`Tests`](../Tests) | Regression suites, fixtures, and the assistant comparison harness |
| [`docs`](.) and [`site`](../site) | Documentation and project website |
| [`scripts`](../scripts) | Build, packaging, localization, and screenshot tools |

[Build, package, localize, and test](Build.md)
