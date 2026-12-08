# Testing and verification

## Definition of done

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./Scripts/run-tests.sh
./Scripts/lint.sh
xcodebuild -project Tinycast.xcodeproj -scheme Tinycast -configuration Debug \
    -destination 'platform=macOS,arch=arm64' CODE_SIGNING_ALLOWED=NO build
rg -l 'import (AppKit|SwiftUI|Cocoa)' Tinycast/Features/*/Model/
```

The build should introduce zero warnings. The final search should return no files. Update the
documentation alongside changes to the build, settings schema or launcher behavior.

## Harnesses

The test runner compiles the shipped Swift sources with standalone harnesses. The `run` entries
in `Scripts/run-tests.sh` define the suite. Run one harness with
`./Scripts/run-tests.sh LauncherSettingsFileTests`. The usual parallelism is four workers and
can be set with `TINYCAST_TEST_JOBS`.

Keep fixture state in a dedicated temporary directory, a test defaults suite or a private
pasteboard. In particular, writing a fixture to the system pasteboard would put it in the real
clipboard history of a running Tinycast.

| Feature | Harnesses |
| --- | --- |
| App launcher, manual registration and Sleep | `AppInstallationTests`, `LauncherSettingsFileTests`, `FuzzTests`, `RankingTests` |
| Launcher, app and reload shortcuts | `LauncherSettingsFileTests`, `HotKeyTests`, `HotKeyDispatchTests`, `HyperKeyEngineTests` |
| Inline calculator and history | `CalcTests`, `PaletteNavigationTests` |
| Window switching, commands, layouts and rooms | `WindowSwitchTests`, `WindowCommandTests`, `WindowPresetTests`, `WindowLayoutTests`, `WindowRoomTests`, `WindowFileTests` |
| Clipboard text, images, search and pasting | `ClipboardTests`, `ClipboardSearchTests`, `ClipboardTextTests`, `ClipboardThumbnailTests`, `PasteboardTests`, `PasteSequenceTests` |
| Quicklinks and TOML | `QuicklinkTests`, `QuicklinkCoordinatorTests`, `LauncherSettingsFileTests`, `SettingsFileTests` |

## Launcher performance

Run the benchmark from a logged-in macOS desktop. Xcode builds a separate accessory app with
an isolated bundle ID and temporary data. The harness opens the production launcher with 40
fixture apps and delivers keys directly to its window. It does not start global hotkeys or
clipboard capture. It closes the window when the run finishes.

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
./Scripts/benchmark-launcher.sh > /tmp/launcher-baseline.json
./Scripts/benchmark-launcher.sh /tmp/launcher-baseline.json > /tmp/launcher-current.json
```

The report contains wall time, process CPU time and average CPU percentage for idle, expanding
and collapsing, and walking the list in both directions. The active scenarios also report CPU
milliseconds per input. The harness verifies that the panel expands, the arrows reach both ends,
extra repeats at the boundary preserve the scroll request, the row cache stays warm during
navigation, and typing updates the filtered rows.

Use a baseline from the same Mac with similar display settings and load. A comparison fails
when an active scenario exceeds its previous CPU time per input by more than both 20% and
0.5 ms. Idle CPU is informational. Process CPU excludes WindowServer.

## Manual checks with a Debug build

- Start the app and use the launcher shortcut to open the palette. Search for an installed app
  and open it. Exercise one global per-app shortcut.
- Enter `2+2` and copy the result. Open clipboard history and paste a text entry into the previous
  app. Check that image entries still show their thumbnails.
- Run a window shortcut and switch to another window. Accessibility must be granted to the Dev
  bundle for those operations to work.
- Open a Quicklink from TOML. Save a change to the configuration, then apply it using **Reload
  Configuration** or the optional reload shortcut. Check the result in the launcher.
- Confirm that opening the app does not show onboarding, a Dock icon, a menu-bar item or a
  settings window.
