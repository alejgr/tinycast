# App launcher & root search

The TOML file registers apps by bundle identifier under `[applications]`. Tinycast asks macOS for
the application URL for each registered identifier, then reads the metadata for those apps off-main.
Each resolved identifier supplies one launcher row. Aliases, ranking, favorites and hotkeys retain
their bundle-ID identity when an app moves.

The ordered index results and the launcher presentation have separate one-entry caches.
`LauncherRows` builds section headers and selectable options together. Movement reads their
existing indices. A change to the query, ordered entries, calculator result or fallbacks
rebuilds the presentation.

`./Scripts/run-tests.sh AppInstallationTests` covers the shipped index and app-wide preferences.
Set `TINYCAST_TEST_APP_LAUNCH=1` for temporary native-app launch, quit and restart checks; the harness
reports notification-dependent checks as skipped when the session cannot deliver workspace events.

## Invariants

- **`AppEntry.Kind` is the only thing that says what an entry is.** One case per launcher section, per
  `VisibilityStore` category and per Settings pane — never re-derive a category by sniffing an entry ID.
  A new category means a new case, a slice in `AppIndex.publishEntries()`, and the matching filter in
  `LauncherRows`, in that order.
- **A category's switch is a master switch, not a list filter.** `VisibilityStore.isKindEnabled` gates
  `orderedResults` *and* `HotKeyManager.perform`, so `Enable Applications` off stops the per-app chords
  as well as the rows. Its Settings switch stays available while the application
  list disables beneath it — the guard sits in the one dispatch funnel, the way each feature switch
  already guards its own. The per-item checkbox beside it is the narrow tool: it hides one row and
  leaves that row's shortcut firing, and **Hide from Search** in the ⌘K menu ticks that checkbox off for the
  kinds whose pane can tick it back on. A new category must be wired into
  `VisibilityStore.allowsHotKey`, or its chords keep running while its pane reads off.
- **One command, one pane, one switch.** `SettingsTab.ownedCommands` is the whole table of which pane
  lists a command's shortcut, alias and launcher checkbox. A feature that names its commands there
  already decides whether they exist, so `Enable Commands` neither lists nor gates them — two switches
  over one row can leave an enabled feature's shortcut inactive. Everything the table does
  not name belongs to Settings › Commands and answers to that switch.
- **The ranking lives in pure files.** `Model/LauncherMatch.swift` (the scorer),
  `Model/LauncherOrder.swift` (the comparator) and `Model/LauncherSuggestions.swift` are
  Foundation-only and pure, so `FuzzTests` compiles the shipped code. Changing a rule means changing
  [Ranking](#ranking), never adding a tuning constant.
- **`Model/EntryNaming.swift` is the only place a name is decided, for every kind alike.** A producer
  fills `EntryNaming.Sources` — title, alternate titles, subtitle, keywords — and `profile(for:)`
  lowers it to the `SearchProfile` the comparator reads. A new naming criterion picks one of those four
  fields; needing a fifth means the criterion was modelled wrong.
- **`EntryNaming.profile` runs over every kind, once per index change**, so a naming rule can never
  apply to applications and quietly skip quicklinks — and nothing is built per keystroke. `AppIndex.scan`
  names the app slice on its own, off-main: transliterating a CJK index is ICU work, and
  `publishEntries` runs on the main actor whenever any unrelated slice changes.
- **Tinycast never translates a name it did not write.** Apps, panes and quicklinks read the way their source names them. A built-in command shows its translated name and
  keeps its English source as an alternate title, so `clipboard` finds it in every language.
- **The fields stay separate.** Which field matched is half of what the comparator reads — an exact
  subtitle, an exact alternate title and a keyword hit are three different rules.
- **Ranking decisions live in the model.** The ranking store takes its clock via `now` and its file
  URL as an argument.

## Apps in the configuration file

An empty `[applications]` table shows no apps. An empty record under a bundle identifier shows the
app without an alias or shortcut. Use `showInLauncher = false` to keep a registered app's shortcut
while hiding its row. Reloading after removing a registration clears its shortcut and removes its
row immediately. See [settings-file.md](settings-file.md#launcher-items).

## Search fields

| Field | What lands in it | Compared against | Ranks |
| --- | --- | --- | --- |
| title | the display name | the query read into Latin | yes |
| alternate titles | the bundle's names in the user's other languages and English, a renamed bundle's file name, `CFBundleAlternateNames` | the query as typed | yes |
| subtitle | an extension's title, or a row's own subtitle in its place | the query read into Latin | yes |
| keywords | the declared Info.plist name, an extension command's `keywords`, the title and subtitle joined both ways | the query read into Latin | no — they only make an entry appear |

An entry appears when the user's alias is an exact or prefix hit, or when any field passes the
sensitivity — an alias that is neither counts as one more alternate title. Bundle identifiers and
executable names are not matched.

## Ranking

`FuzzTests` pins the scorer's values and every rule of the comparator.

### The scorer

`LauncherMatch.match` finds the best alignment of the query over one field's text:

| Matched character | Points |
| --- | ---: |
| the query's first, on the text's first | 4 |
| on a word start — just after a separator | 3 |
| anywhere else, a separator on the same separator included | 2 |
| a separator on a different one, like a space on `-` | 1 |
| not adjacent to the previous match | −1 |

Separators are space, tab, newline and `- . / ( ) [ ]`. In an ASCII name a word also starts at a capital
after a lowercase letter (`OrbStack`), at a letter after a digit (`1Password`), and at the last capital
of a run that a lowercase letter follows (`BBEdit`), so `stack` finds OrbStack while `code` stays
mid-word in Xcode. A query separator with nothing to land on is skipped. An equal text is `exact`, above
every score. The alignment keeps a running maximum, so a row costs O(text).

### Sensitivity

**Search sensitivity** in Settings › General › Search decides how loose a hit may be. *L* is the query
length less its skipped separators:

| Setting | A hit shows when |
| --- | --- |
| Low | it aligns at all |
| Medium, the default | `score ≥ 1.5·(L−2)+4` |
| High | `score > 2·L` |

Medium is the default: a run inside a word (`code` for Xcode, `pec` for Accessibility Inspector) shows,
and so does a gapped hit that starts on a word (`pec` for Previous Track), each ranked below the
stronger hits. High keeps both out while initials (`vsc`) and later words (`chrome`) still land; Low
shows anything that aligns.

### The comparator

The first rule that separates two entries decides:

1. An exact alias.
2. The matching engine can prioritize an explicitly boosted term.
3. Past three characters, an exact title or alternate title.
4. An exact past search term.
5. An exact subtitle, so typing an extension's title lists its commands.
6. An alias prefix.
7. A past search term that starts with the query.
8. A past search term of three or more characters that the query runs at most three past.
9. The best score over the title, alternate titles and subtitle.
10. Frecency.
11. The title's own score.
12. A title or alternate title that starts with the query, so `ap` puts App Store above AirPort
    Utility, which reaches the same score by skipping to `Port`.
13. Kind priority.
14. The name, compared numerically.

Two entries that both meet rule 3 go by search-term strength, then frecency; both meeting rule 4 go by
frecency; both meeting rule 5 go by frecency, then the title's own score. The tiebreak settles the rest —
what the empty list sorts by too — and is frecency, then having an alias, then kind priority, then the
name. Rule 5 applies at any length, which is why `zed` lists the Zed extension's commands above
the Zed app: rule 3 only protects an exact title past three characters.

### Kind priority and boosts

- **Apps win the ties.** `KindDescriptor.rankPriority` puts applications (4) above command-like kinds
  (3), quicklinks (2), and System Settings panes and meetings (1), so a first-party app is never
  shadowed by the Tinycast command named after it: Calculator over Calculator History.
- **Two entries with the same alias** fall through to the next rule.

`settings` is the case these were measured against. Apple declares `Settings` in System Settings'
`CFBundleAlternateNames`, so it is an exact alternate title and wins rule 3; the command is named
`Tinycast Settings`, like About, Quit and Support Tinycast, so nothing ties it there.

## One fold, everywhere

`FuzzyMatch.normalized` is the only text fold in the launcher: NFC precomposition, format scalars
stripped, then `[.caseInsensitive, .diacriticInsensitive, .widthInsensitive]` with `locale: nil`.
`SearchText` applies it once per field and once per query, learned search terms are stored in it, and
alternate-name dedup, category lookup and rename dedup all call it. A full-width IME query therefore
matches, and is learned, under the same key. ASCII text skips ICU entirely on a fast scalar check.

## Names in the user's language

`BundleLocalization` reads both `InfoPlist.loctable` and `<code>.lproj/InfoPlist.strings` for
macOS's own languages (`SystemLanguages.preferred`) plus English — not `Locale.preferredLanguages`,
which turns into Tinycast's interface language once one is picked, and would rename every app. This matters because `CFBundle` resolves only
`InfoPlist.strings`, and every app under `/System/Applications` translates in the loctable alone — so
all 65 of them read English on every Mac, whatever language it is set to.

A tag carrying a script is read under more codes, because no one folder name covers it: a
`zh-Hans-US` Mac also reads `zh-Hans`, the folder most third-party apps ship, then its own region
`zh_US`, then `zh_CN`, the script's home region and the key Apple's own loctables use. A region is read
only when it writes the tag's script, so `zh-Hans-HK` skips the Traditional `zh_HK`, and `zh-Hant-HK`
reads `zh_HK` before `zh_TW`. A tag without a script otherwise keeps its exact, underscore and
bare-language forms. Bokmål (`nb`) additionally reads `no` after `nb`, because Apple's Norwegian
loctables use that key; an explicit `nb.lproj` still wins. Other languages, including Nynorsk (`nn`),
gain no alias.

The user's own language wins the **display name**, so a row reads the way Finder reads it. The rest,
English included, ride along as alternate titles, matched as typed and never transliterated.

**A bundle ships no table for the language it is already written in, so `CFBundleDevelopmentRegion`
places its untranslated name — an app's file name, a pane's `Info.plist` — in the walk at that
language's own position.** Apple omits a loctable's `en` key exactly when the base name already says
it in English: `Tips.app`, `Calculator.app` and `AppleIDSettings.appex` all do, and without this the
walk fell straight past English into whatever *second* language the Mac listed, so an English Mac
with Russian under it labelled them `Советы` and `Аккаунт Apple`. A real table for that same language
replaces the base name outright — `VoiceMemos.app` does ship `en`, so `Voice Memos` is its English
name, and a pane's `TrackpadExtension` is never indexed for `text` to find. The app scan still adds
every file name as an alternate title. Reading the `en_GB` those bundles *do* carry is the wrong
repair: it relabels `Print Center` as `Print Centre`. Below the development region the walk carries on,
so every language under it stays indexed as an alternate title. The region is canonicalized before it is
matched, because `CFBundleDevelopmentRegion` still ships its pre-BCP-47 spelling — Safari's and
Terminal's read `English`. Norwegian development regions resolve as Bokmål, and both `nb` and `no`
translations are checked before falling back to the untranslated name. `AppDisplayName.inInfo` reads
the `-macos` variant of each key before the bare one, the way `CFBundle` does: Image Playground's
loctable spells the bare `CFBundleDisplayName`
`Playground` and only the suffixed key `Image Playground`. A non-English user finds their app by the
name they see *and* by the English name the vendor advertises.

### Non-Latin names

A title, subtitle or keyword in another script is matched through its Latin reading, and the query is
read the same way, so a name typed in its own script is still an exact hit. `ScriptRomanization.latin`
routes per script and keeps one space between words, which is what lets both `wx` and `weixin` reach
`微信` (`wei xin`) through word starts: no initials are minted.

| Script | Rule | Example |
| --- | --- | --- |
| Han | ICU `.mandarinToLatin` | `微信` → `wei xin` |
| Japanese | the kana only — ICU would read the kanji as Mandarin | `メモ帳` → `memo` |
| Cyrillic | an explicit BGN table — ICU is scientific, and users are not | `Телеграм` → `telegram` |
| everything else | ICU `.toLatin` | `Ελληνικά` → `ellenika` |

It fires only when transliteration actually changes the letters: `Adobe — Creative Cloud` and
`Café Noir` are Latin already. **Kanji readings are not solved, only routed** — a Japanese app whose
name is pure kanji gets a Mandarin reading, which is why the English localization is indexed too.

**Only what an entry is called in the user's languages is indexed.** Spotlight's
`kMDItemAlternateNames` merges every language a bundle ships — Safari's lists `浏览器` and `사파리` — so
romanizing them would let `ll` and `sap` find Safari on an English Mac. Nothing reads Spotlight:
localized names come from `BundleLocalization`, which walks the same loctables Spotlight indexes
and an app's other names come
from its own Info.plist.

A renamed bundle is the other half. A Finder rename never touches `CFBundleDisplayName`, so the
on-disk basename is indexed as an alternate title — rename `Slack.app` to `Work Chat.app` and both find
it. Each installed copy keeps its own names and URL; a renamed copy never lends its name to a
different installation.

### Subtitles

An extension's title is the subtitle of every command it ships; a command's own manifest subtitle takes
its place, and the title then rides as a keyword. A subtitle ranks like a title in rule 9, and an exact
one is rule 5: `brew` lists Brew's commands above any title that merely starts with it, by usage, then
by the title's own score, then by name. The subtitle does not name the entry, so a title scoring the same wins rule 11.

### Category search

A query that *equals* a category's name lists that whole category under its section header, in the
order the section shows when the field is empty. The section title and singular label,
`Window Management`/`Window Command`, come straight from `KindDescriptor`.
An entry whose display name equals the query joins the listing: `System Settings` still shows the
installed application above its panes.

At three characters or more, a prefix at the start of either name or one of its words also includes
the category. `win` and `window` include Window Management and Window Layouts; `window man` and
`management` include Window Management alone. Exact names select their own category first.
`LauncherOrder.CategoryQuery` uses the shared fold and collapses whitespace, so case, accents,
full-width text and pasted whitespace behave alike. Mid-word substrings and fuzzy subsequences
never expand a category; short queries retain ordinary search ranking.

A partial category query never reorders the ordinary search. Its ranked matches, including apps and
aliases, lead under Results in relevance order, so the best match keeps the row Return opens. The
category's remaining entries follow under their section headers in usage order, and meetings retain
agenda order. Those sections follow publication order, so visible rows and flat selection stay aligned;
`AppIndex.Results.matchCount` tells the view where the ranked rows end. Visibility still applies
downstream. The result limit bounds ordinary matches, while whole categories remain uncapped, as they
are for an empty query.

Category queries show headers without pinning favorites or handing out their ⌘-digit slots. Opening
a row records its visit; the query is learned only when it did not match that row's category, so
category browsing cannot teach every window command the same search term.

### Contextual commands

A **contextual** command is one the query itself supplies the target for, so it exists only while a
query resolves and never sits in the index. `CommandCatalog.contextual` names them, `all` filters
them out, and `LauncherScreen` offers the row per keystroke — ahead of the ranked matches, because
nothing the index holds answers a typed address better. There is one today: typing a web address or
a bare host puts **Open in Browser** on top, and activating it hands the URL to the system's default
handler through `AppLauncher.open`.

The shape a query has to have is `QuicklinkDestination.detect` returning `.web`, reused rather than
re-written so `github.com` and `https://…` mean the same thing here as they do in a quicklink. The
entry is an ordinary `.command`, so `VisibilityStore` still gates it — Commands off hides the row —
and its `url` carries the destination instead of the catalog's `tinycast://` placeholder. Nothing
learns from it and nothing pins it: `LauncherCoordinator.launch` records no visit for a contextual
row, since a pasted URL is not a term any row should rank under; and ⇧⌘F and ⇧⌘H are both refused,
because a favorite — or a hidden-item key — the empty query can never resolve is dead state a backup
would then carry.

The row prints `AppEntry.subtitle` beside its name — the one field for an entry whose name alone
can't say what it acts on.

### User aliases

`AliasStore` (`Launcher/Service/`) keeps one user-chosen alias per entry, keyed by `preferenceKey`
like favorites and learned ranking, so every entry kind — apps, commands, quicklinks —
can carry one. An alias is deliberate in a way no vendor field is, so an exact hit is rule 1 and a
prefix hit rule 6. Only a hit **from its start** earns those rules; anywhere else the alias ranks as
an alternate title by score, so `dark` finds an alias `toggle light / dark`, while `term` inside
`iterm` never beats Terminal's own prefix. `AppIndex` reads the alias at rank time, keying its
memos on the store's revision.

A launcher row shows its entry's alias as a small chip after the name, so what a badge-bearing
result will answer to is visible without opening anything.

Editing lives in Settings only — an alias is one-time configuration like a shortcut, not a
per-invocation action, so the ⌘K menu stays out of it. Visibility is the one exception, and only in
one direction: an unwanted result is noticed while searching, so ⌘K can hide a row, but putting it
back is still the pane's checkbox. Every pane built
on `LauncherItemsSection` puts an `AliasField` on each row, dressed like the `ShortcutRecorder`
beside it; edits store as typed and trim when the field loses focus, and a blank means none. That
list filters by **membership only**, keeping the index's name order — re-ranking it per keystroke
would move the row being edited out from under its own field editor. A pane with a hand-written row
hands `AliasField` the key itself: Settings ▸ Quicklinks passes `Quicklink.entryID`, Settings ▸
Commands passes `CustomCommand.entryID`, Settings ▸ Extensions passes `extension:<name>/<command>`,
Settings ▸ Window Management passes each command, custom size, layout and room's `AppEntry`, and each
dims the field when the entry is hidden from launcher search, whose entry the ranker never sees.

Aliases ride along in a settings backup (`launcherAliases`), and deleting what an alias points at —
uninstalling an app, deleting a quicklink or custom command, uninstalling an extension — removes it
with the entry's other per-entry preferences.

### Alternate names

`CFBundleAlternateNames` is how Apple names an app's other names: `iCal` for Calendar, `Address Book`
for Contacts, `System Preferences` and `Settings` for System Settings, `iBooks` for Books. They index as
alternate titles, read from the **raw** `infoDictionary`: `object(forInfoDictionaryKey:)` consults
`InfoPlist.strings`, and Calendar's replaces its `iCal` array with the string `Calendar`.
`EntryNaming.usable` (pure, covered by the harness) drops whatever repeats a name the entry already
carries and the untranslated `ALTERNATE_NAME_1` placeholders several ship.

**A row is labelled the way Finder labels it: the localized name if the bundle ships one, and
otherwise the file name.** `CFBundleDisplayName` is deliberately *not* the label — LaunchServices
ignores one that disagrees with the file name, so an app cannot present itself under a name its
folder does not carry, and neither should a launcher row. Visual Studio Code is the case that shows
it: `Code.app` would be labelled `Code`, but the folder, Finder, the Dock and the user all say
`Visual Studio Code`. The matching rule applies to registered apps
`FileManager.displayName` exactly; labelling by `CFBundleDisplayName` misses on that one.

The declared name is not thrown away — it rides along as a keyword, so `code` still finds Visual
Studio Code. Leave `Bundle.installedAppName` on
`object(forInfoDictionaryKey:)` where it is still read: forcing an English name out of `infoDictionary`
looks equivalent and is not, because FindMy's raw `Info.plist` names it `FindMy` while `Find My` lives
only in the loctable.

A loctable read costs ~0.2 ms per bundle and the scan reruns on every launcher open, so
`BundleNameCache` memoizes the names per bundle path and re-reads only when the bundle's modification
date moves. Each pass is seeded from the last and keeps only what it looked at, so uninstalled apps
fall out instead of accumulating; a changed system language drops the whole table, because the names
in it are in the old one.

## Learned ranking

`LauncherRankingStore` keeps one `LauncherVisit` per entry, keyed by `preferenceKey`: a frecency anchor,
when the entry was last opened, and its three most recent distinct search terms.

```
score(t) = max(1, e^(λ·(anchor − t)))          λ = ln 2 per 10 days
a visit: anchor = t + ln(score(t) + 100) / λ   so the score rises by 100
```

The anchor is stored rather than the score because a later anchor is always the higher score, so the
order holds as time passes and nothing is rewritten on a clock tick. An entry whose anchor has passed
scores 1, exactly like one never opened, and is pruned on load. Its search terms steer the comparator
only while the score is above 1 and the entry was opened in the last 17 days, which is what lets a
stale habit stop overriding the alignment.

Every pick through `LauncherCoordinator.launch` is a visit, with the query as it was typed: a list
click, a result, a favorite by ⌘-digit, the ⌘K Open row. A global shortcut
is not a visit, and neither is a fallback or a query-driven row. A category listing records the visit
and not the word. `rank` reads the store once per pass through `snapshot()` — one clock read, not one
per candidate — and the memos key on the ranking, alias, visibility, favorites and shortcut revisions
and the sensitivity, so a launch or a reset invalidates them.

Learned data stays on device in `launcher-ranking.json`; a result that has learned ranking offers a
per-item reset in its Actions menu, and users can clear all learned ranking in General Settings.

## The empty list

Favorites, then Meetings, then Suggestions, then one section per kind. Meetings sit above
Suggestions because a meeting is worth opening only until it ends. They keep the agenda's start
order, including in the `Meetings` category listing, regardless of title or past usage. Each remaining
kind section is sorted by the tiebreak, so what the user opens comes first and never-used entries still
read alphabetically below it. The sort runs within each contiguous kind run of the publication order,
so the sectioned view stays 1:1 with the flat selection.

### Suggestions

`LauncherSuggestions.select` chooses at most five from every visible entry that is not a favorite or Tinycast itself:

1. up to two apps installed in the last five minutes and never opened —
   `AppEntry.installedAt` is the bundle's added-to-directory date;
2. entries with a score above 1 and no bound shortcut, in empty-list order — a shortcut is already the
   faster way in;
3. while fewer than five, built-in commands with no alias or shortcut, by
   `CommandID.suggestionPriority`: Clipboard History. A command whose feature is off is absent from the
   index, so it is never offered.

A suggested entry leaves its kind section below, so no row appears twice. `AppIndex.Results` carries
`favoriteCount`, `meetingCount`, `suggestionCount` and, for a typed query, `matchCount`, which
`LauncherScreen` hands to `LauncherList` for its leading headers. **Show suggestions** in Settings › General › Search turns the section
off (`launcherShowsSuggestions`, carried by a settings backup). `HotKeyManager.revision` is part of
`AppIndex`'s results key, because binding a shortcut takes an entry out of the section.

## Window commands

`WindowCommandCatalog` supplies the 32 window actions as a static slice, published as a whole by
`AppIndex.setWindowCommandsVisible(_:)` and shown under a "Window Management" section. Like system
actions they carry dedicated global hotkeys (`AppEntry.hotKeyAction` returns `.windowCommand(id:)`),
so launcher rows render keycaps for them. Enable the feature and configure shortcuts through TOML.
User-defined custom sizes join the same section as their
own slice, `AppIndex.setCustomWindowSizes(_:)`, published right after the catalog. See
[window-management.md](window-management.md#custom-sizes).

## Window layouts

`WindowLayoutStore` supplies its slice the way custom commands do, sorted by name, published
immediately **before** the window commands so the two read as one family. Their per-layout shortcut
and launcher checkbox live in Settings › Window Management beside the commands', and
`windowLayoutsShowInLauncher` takes the section and its two commands out together. See
[window-layouts.md](window-layouts.md).

## Rooms

`RoomStore` supplies the `.windowRoom` slice the same way, sorted by name and published between the
window layouts and the window commands; `LauncherList.rows` mirrors that position. ↵ on a room
enters it through `RoomCoordinator.enterRoom(id:)`, which hides the palette itself. The section and
the two room commands leave together with `windowRoomsShowInLauncher`. See
[window-rooms.md](window-rooms.md).

## Quicklinks

`QuicklinkStore` supplies its slice the same way custom commands do, sorted pinned-first then
alphabetically by `Quicklink.precedes`. Only the name is indexed — a URL is a subsequence of nearly
any query — and a per-item "show in root search" flag filters the slice before it is published. The
four Quicklinks commands are dropped from the built-in slice in the same publish while the feature is
off, so a toggle can't leave the section and its commands out of step. See
[quicklinks.md](quicklinks.md).

## Navigation commands

`CommandID.switchWindows` opens every running app's windows as a palette screen,
`CommandID.switchWindowsBackwards` opens the same screen and steps it the other way, and
`CommandID.searchMenuItems` does the same for the front app's menu bar. All three are plain command
entries — no new `AppEntry.Kind` and no `VisibilityStore` category — owned by Settings › Navigation
through `SettingsTab.ownedCommands`, so `navigationEnabled` is their switch. Their invariants and
internals live in [navigation.md](navigation.md) and menu-search.md.

> **Invariant:** `Tests/FuzzTests.swift` compiles the real `Launcher/Model/LauncherMatch.swift` and
> `LauncherOrder.swift`, so both must stay Foundation-only and pure. There is no copy of the ranking
> to keep in sync.

The ranking harness covers the frecency curve, search-term retention and its 17-day gate, pruning,
persistence and both reset paths; see the command in `development.md`.

Launcher rows ask for the point size they actually draw at, scaled by the
view's `displayScale`: 24/26/29pt becomes 48/52/58px at 2×. `IconCache` still rasterizes through its
96px canvas first — AppKit picks the representation and the drop shadow from that size — and then
keeps only the row-sized bitmap, in an 8 MB cost-capped row cache separate from the 32 MB one.

That cache holds **one size per path and stamp**: switching interface size replaces each entry
rather than accumulating all three. A lookup carrying a different size is a miss, so a row can never
paint a bitmap meant for another layout. Everything else — settings, symbols, artwork — keeps the
96px path and the persistent 32 MB cache. Fitted file-row icons keep their own transient 8 MB cache,
purged when its palette list disappears.

A file-icon key carries a `FileIconStamp` as well as the path — the bundle's own modification and
attribute dates plus its `Icon\r` — because pasting a custom icon in Finder leaves the bundle's
contents alone, so a path-only key served the bitmap decoded first for the rest of the session.
`AppIndex.scan` reads the stamp off-main into `AppEntry.iconStamp`, `EntryIcon.file` carries it, and
because it is part of `iconKey` the re-scan on the next palette open re-decodes exactly the apps
whose icon moved.

## Favorites

`FavoritesStore.keys` holds the order of starred launcher entries. App entries use bundle IDs.
With an empty query, the launcher shows the visible favorites in that order. The same list drives
reordering and ⌘-digit slots.

The ⌘K menu carries **Add / Remove from Favorites** (⇧⌘F) on launcher entries and **Move Favorite
Up / Down** (⌥⌘↑ / ⌥⌘↓) in the Favorites section. A move row appears only when the entry can move in
that direction.

`FavoritesStore.exchange` swaps two stored positions rather than removing and re-inserting. Hidden
or unindexed launcher entries keep their keys and slots, so exchanging two visible keys leaves those
entries untouched.

Both actions resolve the current order after mutation. A move follows its entry; a toggle stays in
Favorites, selecting the top on add or the neighbour above the removed row. A typed query pins no
favorites and keeps its selection when one is toggled.

### ⌘-digit slots

`FavoriteSlots` (`Launcher/Model/FavoriteSlots.swift`) defines ten local palette slots: **⌘1…⌘9 then
⌘0**. They match the physical number row, not the character produced by the current keyboard layout,
so the same positions work on QWERTY and AZERTY. The same slots address pinned Clipboard entries in
that screen; the eleventh favorite is still listed and reorderable, and simply has no slot.

Both palette sizes serve the chords from the same prefix, because `paletteIsCollapsed` already
requires an empty query: **compact implies empty implies `pinnedFavorites` is the visible section**. That
is why `LauncherScreen.pinnedFavorites` feeds the chords and the numbered rows alike, rather than
the compact bar re-deriving an empty-query order of its own. The compact bar draws no favorites, yet
every slot still launches one.

Holding ⌘ swaps each numbered row's kind label for its chord. `PalettePanel` publishes the modifier
into `PaletteState.commandHeld` from `.flagsChanged` and clears it in `resignKey` — not in `prepare`,
which a re-show that preserves state skips entirely. The flag flips **400 ms after** the press, not
on it: every ⌘ chord in the palette starts as a ⌘ press, so revealing on the down edge flashed the
numbering under ⌘↵ and ⌘K. `noteCommandHeld` schedules the reveal and any release cancels it, so a
chord's own tap never outlives its keystroke while a deliberate hold still lights every row. **`AppRow` observes that flag itself**: reading
it any higher would attach it to `RootPaletteView`'s body and rebuild the whole palette on every ⌘
press, where a row-level read re-runs only the handful of rows the `LazyVStack` has realized. The
digit each row shows is carried on its `Row` case from the section build, so no row searches for its
own position.

## Reveal in Finder

Application and System Settings results expose **Show in Finder** in their ⌘K Actions menu and on
**⌘↵**. Synthetic command results have no filesystem location, so neither the menu row nor the
shortcut is available for them. `AppEntry.canRevealInFinder` is the one rule both the menu row and
the key handler read, so the advertised chord can't drift from the behavior.

`AppLauncher.showInFinder` is every feature's reveal. `activateFileViewerSelecting` leaves the file
viewer to bring itself forward, and macOS refuses that request while Tinycast is `.regular` (an open
Settings or About window) yet inactive, which the non-activating palette makes common. Only in that
state does the reveal also open the viewer named by the global `NSFileViewer` default, Finder when it
is unset, so every other reveal is exactly the one system call.

## Dragging an application out

An application row drags its bundle onto the Dock, into a System Settings privacy list, or anywhere
else that takes an app. `AppEntry.canDragOut` — `KindDescriptor.canDragOut`, true for `.application`
alone — is the one rule: a Settings pane or a shortcut dropped on another app opens nothing there,
and every new kind has to say so to build.

The row uses `onRowTap(drag:)` from `DesignSystem/Interaction/RowClick.swift`, the tap-shaped sibling
of the clipboard's `onRowClick(drag:)`. A launcher click launches rather than
selects, so the press **activates on the release** — the one moment a press is known not to have
become a drag. A row that cannot drag gets plain `onTapGesture`, so every other kind, the fallbacks
and the lead card keep SwiftUI's own gesture. The operation is **copy only**, as
[clipboard.md](clipboard.md#dragging-out) explains: on the boot volume a file-URL drag would default
to a move, and moving an app out of `/Applications` is never what a launcher should do. The image is
the shared icon bitmap when it is warm and `NSWorkspace`'s otherwise, never a decode, and a landed
drop hides the palette through `PaletteCoordinator.dragLanded()`.

## Quitting and restarting apps

`RunningAppsMonitor` (live from a KVO observation of `NSWorkspace.runningApplications`) drives both the
row's running dot and the availability of the running-only actions. It observes the list rather than
`didTerminateApplicationNotification`, which arrives while the list still holds the quitting app, so
reading the list there left the dot on until some later launch or quit:

- **Quit Application** — a row of an app's ⌘K Actions menu, shown only while that app is
  running, also bound to **⌃⇧Q** on the selected row. The chord guard mirrors the menu row's
  condition (an `.application` entry that `RunningAppsMonitor` reports running) so the key never
  swallows a press it won't act on, and it's skipped in the compact bar, which shows no selection.
  `AppLauncher.quit(bundleID:url:)` terminates instances at the selected path and reports whether
  anything was running; the palette only dismisses when something was, and it restores focus unless
  the app it just quit _was_ `previousApp`.
- **Force Quit Application** — the row below it and **⌃⌥⇧Q**, on the same guard and
  the same dismissal. `AppLauncher.quit(bundleID:url:force:)` sends `forceTerminate()` instead, so the
  app gets no chance to save or refuse.
- **Restart Application** — the row above Quit and **⌘R**, on the same guard: all three chords resolve
  their target through `LauncherScreen.runningApplication(at:)`, the single place that condition
  lives. `AppLauncher.restart(bundleID:url:)` snapshots instances at the selected path, subscribes to
  `NSWorkspace.DidTerminateApplicationMessage` _before_ terminating so an instance that exits at
  once can't outrun the wait, then reopens the bundle once every snapshotted PID has gone. The wait
  is bounded by a five-second grace: a quit an app refuses, or one sitting behind a save sheet the
  user leaves standing, relaunches nothing and leaves that app running. The palette dismisses the
  moment the quit is asked for and never restores focus — either the relaunch takes it, or the app
  that refused the quit is the one asking for it.
- **Quit All Applications** a system action. `AppLauncher.quitAllTargets()` is the
  policy (every `.regular` app except Finder — `terminate()` only relaunches it — and Tinycast,
  excluded by PID because About/Settings temporarily flips it to `.regular`). `SystemActionCoordinator.quitAllApps()`
  resolves that list **once**, confirms it with an `NSAlert`, then terminates exactly what was
  confirmed. The palette hides before the alert — it is a floating panel and would sit above it.

Every quit but Force Quit is a graceful `NSRunningApplication.terminate()`, so an app with unsaved
work still puts up its own save sheet.

The ⌘K menu samples `isRunning` **once, when it opens** (`RootPaletteView.openActions()`), so an app
launching or quitting elsewhere can't add or drop those rows while the menu is up — the same freeze
the rest of the menu already has ([palette.md](palette.md)). Only `LauncherList` observes
`RunningAppsMonitor` live, for the running dot.
