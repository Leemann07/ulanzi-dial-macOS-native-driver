import Foundation

@main
@MainActor
struct MacroTests {
    static func main() async {
        await runAsyncTests("Dial macros", [
            ("Round-trips macro timings and groups", testMacroCoding),
            ("Honors step delay, repeat interval and wait-only steps", testMacroTiming),
            ("Cycles groups and can reset to the first group", testMacroGroupCycling),
            ("A replacement run cancels pending actions", testReplacingMacro),
            ("Cancellation stops a delayed first action", testCancellingMacro),
            ("Stops remaining steps after the foreground application changes", testMacroFocusLoss),
            ("Rejects an unsupported group before sending any action", testInvalidMacroGroup),
            ("Bounds timings and repetitions for saved macro steps", testStepLimits),
        ])
    }
}
