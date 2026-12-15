# Device and settings compatibility

## macOS and D100H models

Dial OSS requires macOS 15 Sequoia or later. Separate installers are available for Apple silicon and Intel. Apple Intelligence drafting requires a supported Apple silicon Mac with macOS 26 or later and Apple Intelligence enabled. [Installation and setup](UserGuide.md#install) · [Apple Intelligence](UserGuide.md#draft-mappings-with-apple-intelligence)

| D100H model | Connection with Dial OSS |
| --- | --- |
| Standard | Bluetooth Low Energy, including while charging. The USB-C port is for charging only. |
| Dual-Mode | Bluetooth Low Energy or wired USB with a data cable. Dial OSS automatically prefers a working USB connection. |

Check **Driver Settings… → Ulanzi D100H → Connection** to see when USB is active. Unplug the cable to resume Bluetooth if the dial is paired with this Mac and Bluetooth is available. [Connection setup](UserGuide.md#pair-and-grant-access)

Dial OSS has been tested with a physical D100H over Bluetooth. The implementation follows the protocol captured on firmware 1.3.8.1. Firmware 1.4.4 also returned separate standby and sleep durations over Bluetooth. [Ulanzi D100H specifications](https://www.ulanzi.com/products/d100h-dial-creative-controller-i003) · [D100H protocol notes](https://github.com/kriomant/ulanzi-d100h/blob/main/PROTOCOL.md) · [Connected-device test procedure](Build.md#test-connected-devices)

## Top indicator light

Dial OSS has no verified way to switch the light above the dial. On a D100H running firmware 1.4.4, the lighting capability query (`01 06 39`) returned 1, brightness (`01 06 20`) returned 0, and the effect count (`01 06 11`) returned 13. The brightness and effect handlers in Ulanzi’s 1.4.4 firmware acknowledge writes without applying the requested values. An [independent D100H test](https://github.com/zored/d100h/blob/7b134c3adb0938f18daa2a9b0d9859ee9c29a115/docs/experiments.md#settings-read-sweep) also found that brightness stayed at zero and the light did not change.

For Virtual Shuttle, the menu bar icon and on-screen overlay show the current direction and position.

## Settings files

| Format | Extension | Compatibility |
| --- | --- | --- |
| Dial OSS settings | `.dialoss` | Import and export JSON backups and individual profiles. Reads versions 1–4. |
| Shuttle OSS backup | `.contourshuttle` | Import version 1 JSON backups for ShuttleXpress, ShuttlePRO v1, and ShuttlePRO v2. |
| Ulanzi Studio preset | `.ulanziDeckProfile` or `.zip` | Import a single D100H layout from a Studio export or ZIP archive. |

Shuttle OSS import carries over supported actions, referenced macros, and combinations of mapped inputs. Ring positions and transitions can be imported as Virtual Shuttle mappings. To migrate official Contour `.shuttleSettings` or `.contourmmcfgm` files, import them into Shuttle OSS and export a `.contourshuttle` backup. [Shuttle backup import steps](UserGuide.md#import-shuttle-settings)

Ulanzi Studio import converts supported shortcuts, text, multimedia, websites, app launches, and button and dial gestures. Multi Action and Multi Action Switch import as macros. The import review lists skipped actions including Studio plug-in actions. Review imported shortcuts if you use a non-US keyboard layout. [Studio preset import steps](UserGuide.md#import-a-studio-preset)

## References

Dial OSS is an independent project for Ulanzi hardware. [MIT License](../LICENSE)

- The repository layout and Settings design follow Clément Mouchet’s [Shuttle OSS](https://github.com/clementmouchet/contour-shuttle-macOS-native-driver).
- The native macOS behavior and device setup were cross-checked against TimmySheep’s [UlanziDial Native](https://github.com/TimmySheep/ulanzidial-native).
- Brendan Welsh documents the hardware layout, Bluetooth HID behavior, and factory controls. [ulanzi-d100h-homebrew](https://github.com/brendanwelsh/ulanzi-d100h-homebrew)
- The preset import fixture follows the default D100H preset bundled with Ulanzi Studio 3.4.16 for macOS. [Ulanzi Studio downloads](https://www.ulanzi.com/pages/ulanzi-app)
- The vendor GATT packet formats and input IDs come from the community’s captures. [D100H protocol notes](https://github.com/kriomant/ulanzi-d100h/blob/main/PROTOCOL.md)
- For USB HID reports and Bluetooth packet framing, see rGnng’s [D100H transport notes](https://github.com/rGnng/UlanziD100HProtocol/blob/main/PROTOCOL.md#transport).
- The timer controls follow rGnng’s [sleep and standby protocol notes](https://github.com/rGnng/UlanziD100HProtocol/blob/main/PROTOCOL.md#sleep-and-standby-timers).
