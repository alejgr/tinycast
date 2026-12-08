# Architecture

`TinycastLaunch` runs migrations and applies the configured language before SwiftUI starts.
`AppDelegate` starts the accessory app. `AppCore` owns the shared state and coordinators, including
the launcher index, clipboard store, hotkeys and window management. Feature views use their
coordinators through the environment.

The app reads `settings.toml` at startup. `SettingsFileRepository` parses the file and applies
bindings from `SettingsFileSchema`. The launcher command and optional shortcut invoke the same
reload path. See the [settings-file guide](features/settings-file.md).

## Boundaries

- `Features/*/Model/` holds decisions and data. Inject time, paths and other environment facts.
  Keep AppKit and SwiftUI outside this layer.
- Feature services own platform effects including file access, pasteboard polling and Accessibility.
- `Palette/` owns window and keyboard routing. Each screen supplies its rows and actions through
  `PaletteScreen`.
- `DesignSystem/` holds shared view primitives. `Windows/` owns feedback surfaces such as permission
  dialogs and HUDs.
- `ClipboardTextHelper` performs clipboard OCR and PDF extraction. The app embeds it under
  `Contents/Helpers` and runs it separately from the launcher.

Models shared across isolation boundaries are `Sendable`. Keep synchronous state and UI updates on
the main actor. Owned asynchronous operations validate cancellation and operation identity before
applying results. See [engineering standards](standards.md).
