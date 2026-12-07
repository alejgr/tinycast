# Tinycast

Tinycast is a TOML-configured fork of Abue Ammar's [Tinycast](https://github.com/abue-ammar/tinycast),
a native macOS launcher built with SwiftUI and AppKit. It includes fuzzy search for registered apps,
global and per-app shortcuts, an inline calculator, text and image clipboard history, Quicklinks,
and window management and switching.

## Build Tinycast

The app runs on macOS 26 or later. To build it from source, install the full Xcode 27 toolchain and
set up the [local signing identity](docs/signing.md).

```sh
xcodebuild -project Tinycast.xcodeproj -scheme Tinycast -configuration Release -derivedDataPath build build
```

Follow the configuration steps below, then open `build/Build/Products/Release/Tinycast.app`.
Grant Tinycast Accessibility permission in System Settings to use window management and paste from
clipboard history. For Xcode selection and Debug builds, see the [development guide](docs/development.md).

## Configure Tinycast

Copy [settings.example.toml](settings.example.toml) to register your first apps and shortcuts.

```sh
mkdir -p ~/.config/tinycast
cp -n settings.example.toml ~/.config/tinycast/settings.toml
```

The example opens the launcher with **Control–Option–Command–Space**. To apply an edit, run
**Reload Configuration** from the launcher or use the shortcut set by `general.reloadShortcut`.
See the [settings-file guide](docs/features/settings-file.md) for available options.

## License

This fork was modified by Alejandro García Rodríguez in December 2026 to use TOML configuration and
focus on the launcher, calculator, clipboard, Quicklinks and window management. It retains
upstream's [GNU AGPL v3 or later license](LICENSE) and [third-party notices](NOTICE.md).
