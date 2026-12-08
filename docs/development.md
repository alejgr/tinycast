# Development

Use this guide to set up, build and run the fork. See [testing.md](testing.md) for verification.

## Requirements

- macOS 26 or later (Liquid Glass).
- Xcode 27 — it provides the SwiftUI macro plugin and the SDK.
- [XcodeGen](https://github.com/yonaskolb/XcodeGen), and for linting:
  `brew install swiftlint`.
- Node, for the data generators and localization checks.

## First-time setup

Create the `Tinycast Self-Signed` code-signing identity once — builds sign with it, which is what keeps
macOS from forgetting the Accessibility grant on every rebuild. Follow **[signing.md](signing.md)**,
a few `openssl`/`security` commands.

## Build & run

```sh
open Tinycast.xcodeproj    # then ⌘R
```

Or from the command line:

```sh
xcodebuild -project Tinycast.xcodeproj -scheme Tinycast -configuration Debug build
```

`xcodebuild` uses whatever `xcode-select` points at; if that's the Command Line Tools rather than
Xcode, prefix with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` (the SwiftUI
`@State`/`@FocusState` macros need Xcode's macOS platform).

`Tinycast.xcodeproj` is committed and generated from `project.yml` via XcodeGen — after changing
project settings in `project.yml`, run `xcodegen generate` and commit the result. There is no
`Package.swift`, and `Bundle.module` must never be used.

The app bundle needs `Contents/Info.plist`. The source plist supplies bundle metadata, the
accessory-mode flag and URL schemes, along with permissions used by the app. Xcode processes this
file at build time.

The project builds the app and its clipboard helper. It embeds `ClipboardTextHelper` under
`Contents/Helpers` for text extraction and thumbnails.

Release uses the bundle identifier `dev.alejgr.tinycast`. Before switching from a build with the
previous identifier, quit that build so Tinycast can copy its saved data. Grant Accessibility to
the new bundle when prompted.

### Debug builds

Debug builds produce **`Tinycast Dev.app`**, with bundle ID `dev.alejgr.tinycast.dev` and link
scheme `tinycast-dev://`. The Dev channel uses `~/.config/tinycast-dev/settings.toml` and its own
preferences, data directories, login item and macOS permission grants.

To configure a fresh Debug build, copy [`settings.example.toml`](../settings.example.toml) to its
configuration path.

```sh
mkdir -p ~/.config/tinycast-dev
cp -n settings.example.toml ~/.config/tinycast-dev/settings.toml
```

Consequences worth knowing:

- Dev loads shortcuts from its TOML file. The fixed build path and the `Tinycast Self-Signed`
  identity preserve the Accessibility grant across rebuilds.
- Don't bind the same global hotkey in both — whichever registered first wins.
- The Hyper Key's Caps Lock remap lives on the keyboards, which are **shared, not per-bundle**:
  enable Hyper in one build at a time so their keyboard owners do not compete. An identical mapping
  already installed by another build is left unowned.

## Linting

```sh
./Scripts/lint.sh          # lint the whole project
./Scripts/lint.sh --fix    # auto-correct the mechanical subset first
```

[SwiftLint](https://github.com/realm/SwiftLint) is the only code-quality tool here. `.swiftlint.yml` at
the repo root excludes the generated files and the two off-limits files in `DesignSystem/Scrolling/`.
The comment policy in [standards.md](standards.md#comments) is deliberately not among its rules.

`lint.sh` also runs `check-localizations.js`, which fails on a string missing from any language, a
missing plural form, a stale entry, or a translation whose format specifiers differ from the source.

## Localization

```sh
./Scripts/sync-strings.sh   # build, merge new UI strings into Localizable.xcstrings, then check it
```

`xcodebuild` extracts strings but never writes them back to the catalog — only a build in Xcode's IDE
does — so run this after changing UI text, then translate what it added (Xcode's catalog editor, or
the JSON directly). A string whose source changed leaves its old entry stale; delete it. The rules for
writing localizable code are in [standards.md](standards.md#localization).

To see a language without changing the setting, launch the Debug build with
`-AppleLanguages '(de)'`; add `-NSDoubleLocalizedStrings YES` to find labels that truncate.

## Generated data

Two Swift files are emitted by scripts and must never be hand-edited. Each downloads its source, so
run them online, then commit the result:

```sh
node Scripts/gen-currencies.js       # -> Tinycast/Features/Calculator/Model/CurrencyData.generated.swift
node Scripts/gen-countries.js        # -> Tinycast/Features/Calculator/Model/CountryZoneData.generated.swift
```

`gen-countries.js` joins IANA's `zone.tab` with CLDR's `en` territory names on the ISO 3166 code. Re-run
it when IANA adds or moves a country's zone; see [calculator.md](features/calculator.md#time-zones).

`gen-currencies.js` joins three sources on the ISO code: the **fiat rate feed**'s own quote list — the
same feed `CurrencyRateStore` fetches rates from, so the table and the rate source cannot drift apart
— **Unicode CLDR**'s `en` currency data, which supplies display names, signs and the singular/plural
noun, and **CLDR's supplemental currency data**, which says which codes are still spent anywhere. That
last one is not optional: the feed carries no retirement metadata and quotes codes their countries
abandoned years ago. Both CLDR files are read from the pinned `cldr-json` checkout rather than the
host's `Intl`, whose output shifts with the local ICU version and would make the file unreproducible.

Only unambiguous data is emitted. Anything two currencies claim — `dollars`, `pounds`, `krona` — is
left out and decided by hand in `CalcCurrency.contested`. The crypto tickers aren't generated at all:
they have no external source of truth, so `CalcCurrency.crypto` is hand-written, and that same list is
the set of symbols the fetch asks for. Re-run the script when a currency is added or retired; nothing
breaks in the meantime, since an unquoted code just reports "no exchange rate".
