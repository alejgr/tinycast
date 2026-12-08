# Settings file

Tinycast reads `~/.config/tinycast/settings.toml` before looking up the registered apps and presenting
the launcher. Run **Reload Configuration** or press its configured shortcut to apply edits. See the
[development guide](../development.md#debug-builds) for the Debug build path.

## Invariants

- The app reads the file and follows symlinks. It keeps the file untouched.
- An omitted key keeps its current value, except `applications`, which defaults to an empty
  app list. A malformed TOML document applies nothing. An invalid value is reported and preserves
  that setting.
- The file controls launcher, appearance, keyboard shortcuts, calculator, clipboard, Quicklinks and
  window management. Consent flags and machine state stay out of it.
- Restart the app after changing its interface language.

## The format

Start with [`settings.example.toml`](../../settings.example.toml) for app registration, shortcuts,
Quicklinks and clipboard history.

The reader accepts comments, tables, dotted and quoted keys, arrays, arrays of tables, booleans,
decimal numbers and single-line basic or literal strings. Use `{ unset = true }` to clear an
optional value. Use `\n` inside a basic string to represent a line break.

## Layout

`appearance.compactBarCommands` accepts `command:clipboard-history` and
`command:search-quicklinks` in display order. Use `[]` for an empty bar.

## Location

The folder is keyed by bundle identifier. Finder launches use the standard `~/.config` path.
A symlink can point to a shared dotfiles checkout.

## Sync

**Reload Configuration** reads the file once and applies the same validation as the initial load.
A registration can include a shortcut before the app is installed.

## Shortcut chords

Use `[fn+][ctrl+][option+][shift+][cmd+]key` in any modifier order. Key names include `space`,
`return`, `tab`, `delete`, the arrow keys and `f1` through `f20`. Modifier-only chords include
`double-tap cmd`, `left option` and `globe`. A Hyper configuration also accepts `hyper+key`.
The app keeps the previous binding if a chord conflicts with another action.

## Launcher items

`applications` is keyed by bundle identifier. Only registered apps appear. An empty record
shows the app without an alias or shortcut. Use `showInLauncher = false` for a registered app
whose shortcut should work without a launcher row. Removing a record also releases its shortcut.

```toml
[applications]
"com.apple.Safari" = {}
"com.superlogical.rex" = { shortcut = "option+i" }
```

Tinycast resolves each registered bundle identifier through macOS. An app appears once macOS can resolve it.

Use the same record fields under `clipboard.commands`, `navigation.commands`,
`windowManagement.commands` and `quicklinks.commands`. The Quicklinks destinations themselves live
in [`quicklinks.items`](quicklinks.md#configuration).

## Window management

`windowManagement.shortcuts` and `windowManagement.aliases` are keyed by command ID. The
`customSizes`, `layouts` and `rooms` collections accept a stable UUID, an optional shortcut and an
optional alias. Custom size dimensions use values such as `"60%"` and `"900pt"`. See
[Window management](window-management.md).

## Adding a setting

Add a path to `SettingsFileKey`, bind it in `SettingsFileSchema` and run effects through `AppCore`
so they work when a reload changes the relevant value.
