import Foundation

/// Tab routing between launcher and clipboard.
@main
@MainActor
struct PaletteTabTests {
    static var failures = 0
    static var passes = 0

    static func expect(_ actual: PaletteMode, _ expected: PaletteMode, _ message: String) {
        if actual == expected {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(message) — got \(actual), want \(expected)")
        }
    }

    static func main() {
        expect(
            PaletteTabAction.destination(mode: .launcher, clipboardEnabled: true), .clipboard,
            "Tab from the launcher opens the clipboard")
        expect(
            PaletteTabAction.destination(mode: .clipboard, clipboardEnabled: true), .launcher,
            "the clipboard returns to the launcher")
        expect(
            PaletteTabAction.destination(mode: .launcher, clipboardEnabled: false), .launcher,
            "a disabled clipboard leaves the launcher in place")
        for mode in [PaletteMode.calculatorHistory, .quicklinks, .customCommands] {
            expect(
                PaletteTabAction.destination(mode: mode, clipboardEnabled: true), .launcher,
                "\(mode.rawValue) returns to the launcher")
        }
        print("\(passes) passed, \(failures) failed")
        if failures > 0 { exit(1) }
    }
}
