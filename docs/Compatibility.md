# Device and settings compatibility

## macOS and D100H models

Dial OSS requires macOS 15 Sequoia or later. Separate installers are available for Apple silicon and Intel. Apple Intelligence drafting requires a supported Apple silicon Mac with macOS 26 or later and Apple Intelligence enabled. [Installation and setup](UserGuide.md#install) · [Apple Intelligence](UserGuide.md#draft-mappings-with-apple-intelligence)

| D100H model | Connection with Dial OSS |
| --- | --- |
| Standard | Bluetooth Low Energy. The USB-C port is for charging. |
| Dual-Mode | Bluetooth Low Energy. Disconnect the USB cable to use Bluetooth because the wired connection takes priority. |

The Bluetooth implementation follows the protocol captured on firmware 1.3.8.1. Physical-device verification of pairing, all 12 inputs, reconnection, and action delivery is pending. [Ulanzi D100H specifications](https://www.ulanzi.com/products/d100h-dial-creative-controller-i003) · [D100H protocol notes](https://github.com/kriomant/ulanzi-d100h/blob/main/PROTOCOL.md) · [Connected-device test procedure](Build.md#test-connected-devices)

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
