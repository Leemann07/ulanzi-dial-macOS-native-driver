# Dial OSS for macOS

Dial OSS[^oss] is a native macOS app and driver for the Ulanzi D100H. Map the buttons and dial to shortcuts, scrolling, macros, and system controls, with different mappings for each app.

[Download Dial OSS](https://clementmouchet.github.io/ulanzi-dial-macOS-native-driver/) · [User guide](docs/UserGuide.md)

## Install and use

You need an Apple silicon or Intel Mac running **macOS 15 Sequoia or later** and a **Ulanzi D100H**. Both models support Bluetooth. The Dual-Mode model also supports USB. [Device compatibility](docs/Compatibility.md)

1. Open **Apple menu → About This Mac**. Download the **Apple silicon** DMG if you see an Apple **Chip**, or the **Intel** DMG if you see an Intel **Processor**.
2. Open the DMG and drag **Dial OSS** into **Applications**.
3. Quit Ulanzi Studio and turn on the dial. Connect a **Dual-Mode** dial with a USB data cable, or [pair either model over Bluetooth](docs/UserGuide.md#pair-and-grant-access).
4. Open **Dial OSS** from Applications. If you use Bluetooth, allow Bluetooth access for **Dial OSS Driver**. When the Accessibility setup opens, choose **Request Access…** and enable **Dial OSS Driver**. [Accessibility setup](docs/UserGuide.md#set-up-accessibility)
5. Check that Settings shows **Connected** and turn the dial in a scrollable app. To remap a button or dial input, select it in **Diagram** and choose an **Action**. [Map the controls](docs/UserGuide.md#map-the-controls)

If macOS blocks the first launch, follow the steps for opening a trusted copy. [Installation help](docs/UserGuide.md#install)

You can also download **Dial-OSS-Apple-silicon** or **Dial-OSS-Intel** from **Artifacts** in a completed build and extract the ZIP to get the DMG. [Build macOS runs](https://github.com/clementmouchet/ulanzi-dial-macOS-native-driver/actions/workflows/build-macos.yml)

![The Premiere Pro profile maps a clockwise dial turn to the Right Arrow key to advance one frame](site/images/dial-oss-settings.png)

## Set up your mappings

- [Create app-specific profiles](docs/UserGuide.md#profiles), [combine buttons and dial movements](docs/UserGuide.md#combinations), or [build macros](docs/UserGuide.md#macros).
- [Enable Virtual Shuttle](docs/UserGuide.md#virtual-shuttle) for positions and transitions that can control playback or scrolling.
- Import [Ulanzi Studio presets](docs/UserGuide.md#import-a-studio-preset) or [Shuttle OSS backups](docs/UserGuide.md#import-shuttle-settings).
- [Draft mappings with Apple Intelligence](docs/UserGuide.md#draft-mappings-with-apple-intelligence), [connect an MCP client](docs/UserGuide.md#connect-a-local-mcp-client), or [review and apply agent edits](docs/UserGuide.md#apply-approved-preset-edits).
- [Start the driver at login](docs/UserGuide.md#keep-the-driver-running) so your mappings are available with Settings closed.

## Technical documentation

- [Build, package, localize, and test](docs/Build.md)
- [Architecture diagrams](docs/Architecture.md)
- [Device and settings compatibility](docs/Compatibility.md)
- [MCP tool reference](docs/MCPTools.md)

Dial OSS is an independent project by Clément Mouchet, unaffiliated with Ulanzi. [MIT License](LICENSE)

[^oss]: OSS stands for **Open Source Software**.
