import AppKit

struct AppEntry: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case application
        case systemSettings
        case command
        case customCommand
        case systemAction
        case windowCommand
        case windowLayout
        case windowRoom
        case quicklink

        var descriptor: KindDescriptor {
            switch self {
            case .application:
                return KindDescriptor(
                    label: "Application", sectionTitle: "Applications",
                    openVerb: "Open Application", canHideFromSearch: true,
                    canRevealInFinder: true, canDragOut: true, isSymbolIcon: false, rankPriority: 4)
            case .systemSettings:
                return KindDescriptor(
                    label: "System Setting", sectionTitle: "System Settings",
                    openVerb: "Open System Setting", canHideFromSearch: true,
                    canRevealInFinder: true, canDragOut: false, isSymbolIcon: false, rankPriority: 1)
            case .command:
                return KindDescriptor(
                    label: "Command", sectionTitle: "Commands",
                    openVerb: "Run Command", canHideFromSearch: true,
                    canRevealInFinder: false, canDragOut: false, isSymbolIcon: true, rankPriority: 3)
            case .customCommand:
                return KindDescriptor(
                    label: "Custom Command", sectionTitle: "Custom Commands",
                    openVerb: "Run Custom Command", canHideFromSearch: false,
                    canRevealInFinder: false, canDragOut: false, isSymbolIcon: true, rankPriority: 3)
            case .systemAction:
                return KindDescriptor(
                    label: "System Action", sectionTitle: "System Actions",
                    openVerb: "Run System Action", canHideFromSearch: true,
                    canRevealInFinder: false, canDragOut: false, isSymbolIcon: true, rankPriority: 3)
            case .windowCommand:
                return KindDescriptor(
                    label: "Window Command", sectionTitle: "Window Management",
                    openVerb: "Move Window", canHideFromSearch: true,
                    canRevealInFinder: false, canDragOut: false, isSymbolIcon: true, rankPriority: 3)
            case .windowLayout:
                return KindDescriptor(
                    label: "Window Layout", sectionTitle: "Window Layouts",
                    openVerb: "Arrange Windows", canHideFromSearch: true,
                    canRevealInFinder: false, canDragOut: false, isSymbolIcon: true, rankPriority: 3)
            case .windowRoom:
                return KindDescriptor(
                    label: "Room", sectionTitle: "Rooms", openVerb: "Enter Room",
                    canHideFromSearch: true, canRevealInFinder: false, canDragOut: false,
                    isSymbolIcon: true, rankPriority: 3)
            case .quicklink:
                return KindDescriptor(
                    label: "Quicklink", sectionTitle: "Quicklinks",
                    openVerb: "Open Quicklink", canHideFromSearch: false,
                    canRevealInFinder: false, canDragOut: false, isSymbolIcon: true, rankPriority: 2)
            }
        }
    }

    /// Fixed per kind: a new `Kind` case fails to build until it names every field.
    struct KindDescriptor: Sendable {
        let label: LocalizedStringResource
        let sectionTitle: LocalizedStringResource
        let openVerb: LocalizedStringResource
        /// Only where Settings lists a per-item checkbox to put it back: a hide is never one-way.
        let canHideFromSearch: Bool
        let canRevealInFinder: Bool
        /// Only an application: a pane or a shortcut dropped on another app opens nothing there.
        let canDragOut: Bool
        let isSymbolIcon: Bool
        /// Breaks a full tie, apps first.
        let rankPriority: Int
    }

    let id: String  // file path (or "command:…" id) — always unique
    let name: String  // clean display name, never includes ".app"
    let url: URL
    let bundleID: String?
    let kind: Kind
    /// Set when a feature pane, not this entry's category pane, lists its controls and gates it.
    var settingsOwner: SettingsTab?
    /// Secondary label beside the name, for an entry whose name alone can't say what it acts on.
    var subtitle: String?
    /// Ranked like the name: a translation, a rename, `CFBundleAlternateNames`.
    var alternateTitles: [String] = []
    /// Per-item symbol, for the one kind whose glyph is the user's choice. Nil elsewhere.
    var symbolName: String?
    /// Found by, never ranked by: a declared name, an extension's keywords.
    var keywords: [String] = []
    /// Moves when the bundle's icon changes on disk, retiring the cached bitmap. Applications only.
    var iconStamp: Int = 0
    /// Set by the feature that produced the entry when its glyph isn't derivable from `kind`.
    var iconOverride: EntryIcon?
    /// What this entry comes from — an extension's title. Labels the row; ranks as a subtitle.
    var ownerName: String?
    /// When it landed on disk, so a fresh install can be suggested before its first open.
    var installedAt: Date?
    var search = SearchProfile.unnamed

    /// Stable identity for learned ranking, favorites, and other per-entry preferences.
    var preferenceKey: String { bundleID ?? id }

    var naming: EntryNaming.Sources {
        var sources = EntryNaming.Sources(name: name)
        sources.alternateTitles = alternateTitles
        // The subtitle a row prints wins; the owner it replaced still finds the entry.
        sources.subtitle = subtitle ?? ownerName
        sources.keywords = keywords + (subtitle == nil ? [] : [ownerName].compactMap { $0 })
        return sources
    }

    /// Built once per index change, never per keystroke; only `AppIndex.named` calls it.
    mutating func buildSearchProfile() { search = EntryNaming.profile(for: naming) }

    mutating func addAlternateTitle(_ candidate: String) {
        let existing = [name] + alternateTitles
        guard !candidate.isEmpty,
            !existing.contains(where: {
                FuzzyMatch.normalized($0) == FuzzyMatch.normalized(candidate)
            })
        else { return }
        alternateTitles.append(candidate)
    }

    var kindLabel: String { ownerName ?? kind.descriptor.label.resolved() }

    var hotKeyAction: HotKeyAction? {
        switch kind {
        case .application:
            return bundleID.map { .app(bundleID: $0) }
        case .systemSettings:
            return bundleID.map { .settingsPane(bundleID: $0) }
        case .command, .customCommand, .systemAction, .windowCommand, .windowLayout,
            .windowRoom, .quicklink:
            return HotKeyAction(entryID: id)
        }
    }

    /// Synthetic entries have no file to reveal; a destination is its record's own action.
    var canRevealInFinder: Bool { kind.descriptor.canRevealInFinder }

    var canHideFromSearch: Bool { kind.descriptor.canHideFromSearch }

    var canDragOut: Bool { kind.descriptor.canDragOut }

    /// What this row draws, and the only thing any icon path needs to ask.
    var iconSource: EntryIcon { iconOverride ?? defaultIcon }

    private var defaultIcon: EntryIcon {
        guard kind.descriptor.isSymbolIcon else { return .file(stamp: iconStamp) }
        return .symbol(symbolName ?? kindSymbol)
    }

    private var kindSymbol: String {
        switch kind {
        case .quicklink: return Quicklink.sfSymbol
        case .customCommand: return CustomCommand.sfSymbol
        case .command: return CommandCatalog.command(for: self)?.sfSymbol ?? "questionmark"
        case .systemAction: return SystemActionCatalog.action(forEntryID: id)?.sfSymbol ?? "questionmark"
        case .windowCommand:
            return WindowCommandCatalog.command(forEntryID: id)?.sfSymbol
                ?? CustomWindowSize.sfSymbol
        case .windowLayout: return WindowLayout.sfSymbol
        case .windowRoom: return Room.sfSymbol
        case .application, .systemSettings: return "questionmark"
        }
    }

    /// Main-actor because it subscribes the calling view; every caller is a `body`.
    @MainActor var icon: NSImage {
        IconCache.observeStyle()
        return IconCache.icon(for: iconSource, fileURL: url)
    }

    /// Icon identity for a row's async load: re-skinning changes the glyph while `id` stays put.
    var iconKey: String { "\(id)|\(iconSource)" }
}

extension AppEntry {
    init(_ layout: WindowLayout) {
        self.init(
            id: layout.entryID, name: layout.name,
            url: URL(string: "tinycast://window-layout/" + layout.id.uuidString)!,
            bundleID: nil, kind: .windowLayout, symbolName: layout.iconSymbol)
    }

    init(_ room: Room) {
        self.init(
            id: room.entryID, name: room.name,
            url: URL(string: "tinycast://window-room/" + room.id.uuidString)!,
            bundleID: nil, kind: .windowRoom)
    }

    init(_ command: WindowCommand) {
        self.init(
            id: command.entryID, name: command.name,
            url: URL(string: "tinycast://window-command/" + command.id.rawValue)!,
            bundleID: nil, kind: .windowCommand, alternateTitles: [command.englishName])
    }

    /// A custom size shares the window commands' kind and section.
    init(_ size: CustomWindowSize) {
        self.init(
            id: size.entryID, name: size.name,
            url: URL(string: "tinycast://window-size/" + size.id.uuidString)!,
            bundleID: nil, kind: .windowCommand)
    }

    init(_ command: CustomCommand) {
        self.init(
            id: command.entryID, name: command.name,
            url: URL(string: "tinycast://custom-command/" + command.id.uuidString)!,
            bundleID: nil, kind: .customCommand, symbolName: command.iconSymbol)
    }

    init(_ quicklink: Quicklink) {
        self.init(
            id: quicklink.entryID, name: quicklink.name,
            url: URL(string: "tinycast://quicklink/" + quicklink.id.uuidString)!,
            bundleID: nil, kind: .quicklink,
            symbolName: quicklink.iconSymbol
                ?? QuicklinkDestination.detect(quicklink.link)?.defaultSymbol)
    }

}

extension AppEntry.Kind {
    private static let byCategoryName: [String: AppEntry.Kind] = {
        func table(_ names: (AppEntry.Kind) -> [String]) -> [String: AppEntry.Kind] {
            allCases.reduce(into: [:]) { table, kind in
                for name in names(kind) { table[FuzzyMatch.normalized(name)] = kind }
            }
        }
        // English wins a clash, so a translation never takes a word English already answers.
        return table(\.localizedCategoryNames).merging(table(\.englishCategoryNames)) { $1 }
    }()

    private static let categoryNames = allCases.map { kind in
        let english = kind.englishCategoryNames
        let names = english + kind.localizedCategoryNames.filter { !english.contains($0) }
        return (kind, names.map(FuzzyMatch.Candidate.init))
    }

    private var englishCategoryNames: [String] { [descriptor.sectionTitle.key, descriptor.label.key] }

    private var localizedCategoryNames: [String] {
        [descriptor.sectionTitle, descriptor.label].map { $0.resolved() }
    }

    static func named(by query: LauncherOrder.CategoryQuery) -> AppEntry.Kind? {
        byCategoryName[query.name]
    }

    static func matching(by query: LauncherOrder.CategoryQuery) -> Set<AppEntry.Kind> {
        if let kind = named(by: query) { return [kind] }
        return Set(
            categoryNames.compactMap { kind, names in
                names.contains(where: query.matches) ? kind : nil
            })
    }
}

@MainActor
@Observable
final class AppIndex {
    private(set) var apps: [AppEntry] = []

    /// The launcher's rows in order, with the size of each leading section at their head.
    struct Results: Equatable {
        var entries: [AppEntry] = []
        var favoriteCount = 0
        var suggestionCount = 0
        var matchCount = 0
    }

    private struct MatchKey: Equatable {
        let query: String
        let limit: Int
        let entriesRevision: Int
        let rankingRevision: Int
        let aliasRevision: Int
        let sensitivity: SearchSensitivity
    }

    private struct ResultsKey: Equatable {
        let match: MatchKey
        let visibilityRevision: Int
        let favoritesRevision: Int
        let hotKeysRevision: Int
        let showsSuggestions: Bool
        /// Suggestions and usage order age with the clock, which no revision tracks.
        let minute: Int
    }

    /// Repeated renders for the same query reuse the ranking instead of re-matching every frame.
    @ObservationIgnored private var matchMemo = Memo<MatchKey, Results>()
    @ObservationIgnored private var resultsMemo = Memo<ResultsKey, Results>()
    private var entriesRevision = 0

    private static let sleepEntry: AppEntry = {
        let action = SystemActionCatalog.action(id: .sleep)
        return AppEntry(
            id: action.entryID, name: action.name, url: URL(string: "tinycast://system-action/sleep")!,
            bundleID: nil, kind: .systemAction, alternateTitles: [action.englishName])
    }()

    private static let allWindowCommandEntries: [AppEntry] = WindowCommandCatalog.all
        .map(AppEntry.init)
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

    private var discoveredEntries: [AppEntry] = []
    private var customCommandEntries: [AppEntry] = []
    private var windowCommandEntries: [AppEntry] = []
    private var customWindowSizeEntries: [AppEntry] = []
    private var windowLayoutEntries: [AppEntry] = []
    private var windowRoomEntries: [AppEntry] = []
    private var quicklinkEntries: [AppEntry] = []
    /// The catalog's commands a disabled feature hides; the Commands slice is recomputed from it.
    private var hiddenCommands: Set<CommandID> = []
    private let unavailableCommands: Set<CommandID>
    /// Kept out of launcher search by a "Show in launcher" switch, yet still runnable by shortcut.
    private var unlistedCommands: Set<CommandID> = []
    private var nameCache = BundleNameCache()
    private var isRefreshing = false
    /// Set when a refresh lands mid-scan, so a scope edit is never silently dropped.
    private var refreshPending = false
    private let ranking: LauncherRankingStore
    private let aliases: AliasStore
    private let applicationURL: (String) -> URL?
    private var settings: AppSettings?
    private(set) var registeredAppIDs: Set<String> = []

    init(
        ranking: LauncherRankingStore, aliases: AliasStore,
        unavailableCommands: Set<CommandID> = [],
        applicationURL: ((String) -> URL?)? = nil
    ) {
        self.ranking = ranking
        self.aliases = aliases
        self.applicationURL = applicationURL ?? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        self.unavailableCommands = unavailableCommands
    }

    func setRegisteredApps(_ bundleIDs: Set<String>) {
        guard bundleIDs != registeredAppIDs else { return }
        registeredAppIDs = bundleIDs
        publishEntries()
    }

    private var visibleCatalogEntries: [AppEntry] {
        CommandCatalog.all.filter {
            guard let command = CommandCatalog.command(for: $0) else { return true }
            return isCommandEnabled(command) && !unlistedCommands.contains(command)
        }
    }

    func isCommandEnabled(_ command: CommandID) -> Bool {
        !unavailableCommands.contains(command) && !hiddenCommands.contains(command)
    }

    func setCommandsVisible(_ commands: Set<CommandID>, _ visible: Bool) {
        let updated = visible ? hiddenCommands.subtracting(commands) : hiddenCommands.union(commands)
        guard updated != hiddenCommands else { return }
        hiddenCommands = updated
        publishEntries()
    }

    func setCommandsListed(_ commands: Set<CommandID>, _ listed: Bool) {
        let updated =
            listed ? unlistedCommands.subtracting(commands) : unlistedCommands.union(commands)
        guard updated != unlistedCommands else { return }
        unlistedCommands = updated
        publishEntries()
    }

    /// Replaces the command slice without rescanning, so Settings edits land at once.
    func setCustomCommands(_ commands: [CustomCommand]) {
        let entries = commands.filter { $0.isEnabled && $0.showsInRootSearch }.map(AppEntry.init)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        guard entries != customCommandEntries else { return }
        customCommandEntries = entries
        publishEntries()
    }

    /// Replaces the custom Quick Action slice, which shares its section with the shipped four.

    /// Replaces the quicklink slice; a toggle can't split its entries from their section.
    func setQuicklinks(_ quicklinks: [Quicklink]) {
        let entries =
            quicklinks
            .filter { $0.isEnabled && $0.showsInRootSearch }
            .sorted(by: Quicklink.precedes)
            .map(AppEntry.init)
        guard entries != quicklinkEntries else { return }
        quicklinkEntries = entries
        publishEntries()
    }

    func setWindowCommandsVisible(_ visible: Bool) {
        let entries = visible ? Self.allWindowCommandEntries : []
        guard entries != windowCommandEntries else { return }
        windowCommandEntries = entries
        publishEntries()
    }

    /// Replaces the custom-size slice, which shares its section with the window commands.
    func setCustomWindowSizes(_ sizes: [CustomWindowSize]) {
        let entries = sizes.sorted(by: CustomWindowSize.precedes).map(AppEntry.init)
        guard entries != customWindowSizeEntries else { return }
        customWindowSizeEntries = entries
        publishEntries()
    }

    /// Replaces the layout slice; a toggle can't split its entries from their section.
    func setWindowLayouts(_ layouts: [WindowLayout]) {
        let entries = layouts.sorted(by: WindowLayout.precedes).map(AppEntry.init)
        guard entries != windowLayoutEntries else { return }
        windowLayoutEntries = entries
        publishEntries()
    }

    /// Replaces the room slice, which publishes between the layouts and the window commands.
    func setWindowRooms(_ rooms: [Room]) {
        let entries = rooms.sorted(by: Room.precedes).map(AppEntry.init)
        guard entries != windowRoomEntries else { return }
        windowRoomEntries = entries
        publishEntries()
    }

    /// Re-resolves registered apps when the configuration changes.
    func start(settings: AppSettings) {
        self.settings = settings
        publishEntries()
        observeDiscoveryInputs()
    }

    /// Fires synchronously on main before the write lands, so the task re-arms, then rescans.
    private func observeDiscoveryInputs() {
        withObservationTracking {
            _ = registeredAppIDs
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.observeDiscoveryInputs()
                await self.refresh()
            }
        }
    }

    /// Refresh the registered bundle metadata when the launcher opens.
    func refresh() async {
        guard !isRefreshing else {
            refreshPending = true
            return
        }
        isRefreshing = true
        defer { isRefreshing = false }
        repeat {
            refreshPending = false
            let registered = registeredAppIDs
            let registeredURLs = registered.sorted().compactMap { id in
                applicationURL(id).map { (id: id, url: $0) }
            }
            let languages = BundleLocalization.indexedLanguages(SystemLanguages.preferred)
            let reusing = BundleNameCache(reusing: nameCache, languages: languages)
            let (found, cache) = await Task.detached(priority: .utility) {
                AppIndex.loadRegisteredApps(registeredURLs, cache: reusing)
            }.value
            nameCache = cache
            guard found != discoveredEntries else { continue }
            discoveredEntries = found
            publishEntries()
        } while refreshPending
    }

    nonisolated private static func loadRegisteredApps(
        _ registeredURLs: [(id: String, url: URL)], cache: BundleNameCache
    ) -> ([AppEntry], BundleNameCache) {
        Signposts.interval("AppIndex.scan") {
            var cache = cache
            var result: [AppEntry] = []
            for (bundleID, url) in registeredURLs {
                let path = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard let bundle = Bundle(url: url), bundle.bundleIdentifier == bundleID else { continue }
                let fileName = EntryNaming.strippingAppExtension(url.lastPathComponent)
                // Finder's rule: LaunchServices ignores a display name the file name contradicts.
                let names = cache.names(
                    for: url, base: fileName, developmentRegion: bundle.developmentLocalization)
                // Raw: a localized strings file can swap this array for a plain name.
                let alternates = bundle.infoDictionary?["CFBundleAlternateNames"] as? [String] ?? []
                let declared = bundle.infoDictionary.flatMap(AppDisplayName.inInfo)
                var entry = AppEntry(
                    id: path, name: names.first ?? fileName, url: url, bundleID: bundleID,
                    kind: .application,
                    subtitle: AppDisplayName.named(bundle.infoDictionary?["CFBundleShortVersionString"]),
                    alternateTitles: Array(names.dropFirst()) + alternates,
                    keywords: declared.map { [$0] } ?? [], iconStamp: FileIconStamp.value(for: url),
                    installedAt: try? url.resourceValues(forKeys: [.addedToDirectoryDateKey])
                        .addedToDirectoryDate)
                entry.addAlternateTitle(fileName)
                result.append(entry)
            }
            let byName = Dictionary(grouping: result.indices) { FuzzyMatch.normalized(result[$0].name) }
            for group in byName.values {
                let byVersion = Dictionary(grouping: group) { result[$0].subtitle ?? "" }
                for index in group {
                    guard group.count > 1 else {
                        result[index].subtitle = nil
                        continue
                    }
                    if result[index].subtitle == nil
                        || (byVersion[result[index].subtitle ?? ""]?.count ?? 0) > 1
                    {
                        let folder = result[index].url.deletingLastPathComponent().path
                        result[index].subtitle = [result[index].subtitle, folder].compactMap { $0 }
                            .joined(separator: " · ")
                    }
                }
            }
            let apps = result.sorted {
                let byName = $0.name.localizedCaseInsensitiveCompare($1.name)
                if byName != .orderedSame { return byName == .orderedAscending }
                return $0.id < $1.id
            }
            // Named here, not at publish: romanizing a CJK index is ~50 ms of main-actor time.
            return (AppIndex.named(apps), cache)
        }
    }

    nonisolated private static func named(_ entries: [AppEntry]) -> [AppEntry] {
        entries.map { entry in
            var entry = entry
            entry.buildSearchProfile()
            return entry
        }
    }

    private func publishEntries() {
        // Each slice arrives in its own display order; the slice order is the section order.
        let updated =
            discoveredEntries.filter {
                $0.kind != .application || $0.bundleID.map(registeredAppIDs.contains) == true
            }
            + Self.named(
                [Self.sleepEntry] + quicklinkEntries
                    + windowLayoutEntries + windowRoomEntries
                    + windowCommandEntries
                    + customWindowSizeEntries + customCommandEntries
                    + visibleCatalogEntries)
        guard updated != apps else { return }
        apps = updated
        entriesRevision &+= 1
    }

    /// Ranked matches lead so Return still opens the best one; a started category only appends.
    private func searchResults(_ query: String, limit: Int = 200) -> Results {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return Results(entries: apps) }
        return matchMemo.value(for: matchKey(q, limit: limit)) {
            let category = LauncherOrder.CategoryQuery(q)
            if let kind = AppEntry.Kind.named(by: category) {
                return Results(entries: categoryListing(kind, query: category.name))
            }
            let ranked = rank(q, limit: limit)
            let listed = categoryRemainder(AppEntry.Kind.matching(by: category), excluding: ranked)
            return Results(entries: ranked + listed, matchCount: ranked.count)
        }
    }

    /// Slice order is section order, so filtering keeps sections and selection aligned.
    private func categoryListing(_ kind: AppEntry.Kind, query: String) -> [AppEntry] {
        let listed = apps.filter {
            $0.kind == kind || FuzzyMatch.normalized($0.name) == query
        }
        return byUsage(listed, usage: ranking.snapshot())
    }

    private func categoryRemainder(
        _ kinds: Set<AppEntry.Kind>, excluding ranked: [AppEntry]
    ) -> [AppEntry] {
        guard !kinds.isEmpty else { return [] }
        let matched = Set(ranked.map(\.id))
        let listed = apps.filter { kinds.contains($0.kind) && !matched.contains($0.id) }
        return byUsage(listed, usage: ranking.snapshot())
    }

    func orderedResults(
        query: String, visibility: VisibilityStore, favorites: FavoritesStore, hotKeys: HotKeyManager
    ) -> Results {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let showsSuggestions = settings?.launcherShowsSuggestions ?? true
        let usage = ranking.snapshot()
        let key = ResultsKey(
            match: matchKey(q, limit: 200), visibilityRevision: visibility.revision,
            favoritesRevision: favorites.revision, hotKeysRevision: hotKeys.revision,
            showsSuggestions: showsSuggestions, minute: Int(usage.now.timeIntervalSince1970 / 60))
        return resultsMemo.value(for: key) {
            // Filtering stays downstream of `matches` so that memo is never keyed on hidden state.
            let matched = searchResults(q)
            let visible = matched.entries.filter(visibility.isVisible)
            guard q.isEmpty else {
                let matchCount = matched.entries.prefix(matched.matchCount).count(where: visibility.isVisible)
                return Results(entries: visible, matchCount: matchCount)
            }
            let split = favorites.ordered(visible)
            let suggested =
                showsSuggestions ? suggestions(from: split.rest, usage: usage, hotKeys: hotKeys) : []
            let shown = Set((split.favorites + suggested).map(\.id))
            let rest = byUsage(visible.filter { !shown.contains($0.id) }, usage: usage)
            return Results(
                entries: split.favorites + suggested + rest,
                favoriteCount: split.favorites.count,
                suggestionCount: suggested.count)
        }
    }

    private var sensitivity: SearchSensitivity { settings?.rootSearchSensitivity ?? .default }

    private func matchKey(_ query: String, limit: Int) -> MatchKey {
        MatchKey(
            query: query, limit: limit, entriesRevision: entriesRevision, rankingRevision: ranking.revision,
            aliasRevision: aliases.revision, sensitivity: sensitivity)
    }

    private func rank(_ q: String, limit: Int) -> [AppEntry] {
        Signposts.interval("AppIndex.rank") {
            let usage = ranking.snapshot()
            return LauncherOrder.ranked(
                apps, query: LauncherOrder.Query(q), sensitivity: sensitivity, limit: limit,
                profile: \.search, signals: { self.signals(for: $0, usage: usage) })
        }
    }

    private func byUsage(_ entries: [AppEntry], usage: LauncherRankingStore.Snapshot) -> [AppEntry] {
        var ordered: [AppEntry] = []
        ordered.reserveCapacity(entries.count)
        var start = entries.startIndex
        while start < entries.endIndex {
            let kind = entries[start].kind
            let end = entries[start...].firstIndex { $0.kind != kind } ?? entries.endIndex
            ordered += LauncherOrder.byUsage(
                Array(entries[start..<end]), signals: { self.signals(for: $0, usage: usage) })
            start = end
        }
        return ordered
    }

    /// Tinycast opening itself goes nowhere.
    private func suggestions(
        from entries: [AppEntry], usage: LauncherRankingStore.Snapshot, hotKeys: HotKeyManager
    ) -> [AppEntry] {
        let eligible = entries.filter {
            !($0.bundleID?.hasPrefix(AppPaths.stableBundleID) ?? false)
        }
        return LauncherSuggestions.select(from: eligible, now: usage.now) { entry in
            return LauncherSuggestions.Traits(
                signals: signals(for: entry, usage: usage), installedAt: entry.installedAt,
                hasHotKey: entry.hotKeyAction.flatMap(hotKeys.binding(for:)) != nil,
                priority: CommandCatalog.command(for: entry)?.suggestionPriority)
        }
    }

    private func signals(
        for entry: AppEntry, usage: LauncherRankingStore.Snapshot
    ) -> LauncherOrder.Signals {
        LauncherOrder.Signals(
            alias: aliases.alias(for: entry.preferenceKey).map { SearchText($0, transliterated: false) },
            usage: usage.usage(for: entry.preferenceKey),
            priority: entry.kind.descriptor.rankPriority, title: entry.name)
    }
}
