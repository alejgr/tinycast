import SwiftUI

/// The root search: favorites, suggestions, then one section per kind, led by any card.
struct LauncherScreen: PaletteScreen {
    let appIndex: AppIndex
    let favorites: FavoritesStore
    let visibility: VisibilityStore
    let core: AppCore
    let vm: PaletteState
    /// Sampled by `openActions`, so Restart and Quit can't move while the menu is up.
    let running: Bool
    let openActions: () -> Void
    let openArgumentOptions: (String) -> Void
    /// Called when an action reorders the list, so the highlight scrolls back into view.
    let scrollToFollow: () -> Void

    private let snapshot: LauncherRows
    var rows: [Row] { snapshot.selectable }
    private var pinnedFavorites: [AppEntry] { snapshot.favorites }
    private var leadCard: LauncherRows.Card? { snapshot.card }

    init(
        appIndex: AppIndex, favorites: FavoritesStore, visibility: VisibilityStore,
        core: AppCore, vm: PaletteState, running: Bool,
        openActions: @escaping () -> Void, openArgumentOptions: @escaping (String) -> Void,
        scrollToFollow: @escaping () -> Void
    ) {
        self.appIndex = appIndex
        self.favorites = favorites
        self.visibility = visibility
        self.core = core
        self.vm = vm
        self.running = running
        self.openActions = openActions
        self.openArgumentOptions = openArgumentOptions
        self.scrollToFollow = scrollToFollow

        snapshot = core.launcherCoordinator.rows(query: vm.query, pinnedEntryID: vm.argumentEntryID)
    }

    typealias Row = LauncherRows.Option

    /// The pill carries no selection, so the screen applies the clamp the palette applies.
    private var clampedSelection: Int {
        vm.clampedSelection(count: rows.count)
    }

    var primaryActionTitle: String {
        switch row(at: clampedSelection) {
        case .calc: return String(localized: "Copy Answer")
        case .color: return String(localized: "Copy Color")
        case .entry(let app): return app.kind.descriptor.openVerb.resolved()
        case .fallback(let fallback, _): return fallback.openVerb
        case nil: return String(localized: "Open Application")
        }
    }

    private func row(at selection: Int) -> Row? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    /// What the controls are is the owning feature's business; this only forwards.
    func headerAccessory(
        at selection: Int, focus: FocusState<String?>.Binding
    )
        -> PaletteHeaderAccessory?
    {
        guard let entry = entry(at: selection) else { return nil }
        // A quicklink asks for its values in root search too, so the fallback never leaves it.
        if entry.kind == .quicklink {
            return QuicklinkArgumentsAccessory.make(
                quicklink: quicklink(for: entry), core: core, vm: vm, focus: focus,
                placement: .afterQuery, onOpenOptions: openArgumentOptions,
                onSubmit: { activate(at: selection) })
        }
        if entry.kind == .customCommand {
            return CustomCommandArgumentsAccessory.make(
                command: core.customCommands.command(entryID: entry.id), vm: vm,
                metrics: core.settings.interfaceSize.metrics, focus: focus,
                onSubmit: { activate(at: selection) })
        }
        return nil
    }

    private func quicklink(for entry: AppEntry) -> Quicklink? {
        Quicklink.id(fromEntryID: entry.id).flatMap(core.quicklinks.quicklink)
    }

    private func entry(at selection: Int) -> AppEntry? {
        guard case .entry(let app) = row(at: selection) else { return nil }
        return app
    }

    private func isCardSelected(_ selection: Int) -> Bool {
        switch row(at: selection) {
        case .calc, .color: return true
        case .entry, .fallback, nil: return false
        }
    }

    /// An error card is selectable but has no action: it must drive neither the pill nor ⌘K.
    func hasPrimaryAction(at selection: Int) -> Bool {
        guard case .calc(let result) = row(at: selection) else { return true }
        return result.isActionable
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        switch row(at: selection) {
        case .calc(let result):
            return result.isActionable ? CalcActionsMenu.content(result: result, core: core) : nil
        case .color(let color):
            return ColorActionsMenu.content(color: color, core: core)
        case .entry(let app):
            return AppActionsMenu.content(
                app: app, searchQuery: vm.query, core: core, running: running,
                favorites: favoriteActions(for: .entry(app), at: selection),
                onResetRanking: {
                    core.launcherCoordinator.resetRanking(for: app)
                    // Reset can move the item; keep the highlight on the item whose action ran.
                    if let index = rows.firstIndex(of: .entry(app)) { vm.selection = index }
                })
        case .fallback(let fallback, let app):
            return FallbackActionsMenu.content(
                fallback: fallback, entry: app, query: vm.query, core: core)
        case nil:
            return nil
        }
    }

    func activate(at selection: Int) {
        switch row(at: selection) {
        // Error cards no-op — copyCalculatorResult only acts on value payloads.
        case .calc(let result): core.calculatorCoordinator.copyCalculatorResult(result)
        case .color(let color):
            core.clipboardCoordinator.copyColor(color, as: ColorFormat.primary(for: color))
        case .entry(let app):
            core.launcherCoordinator.launch(
                app, searchQuery: vm.query, arguments: core.launcherCoordinator.argumentValues(for: app))
        case .fallback(let fallback, _):
            core.fallbackCoordinator.run(fallback, query: vm.query)
        case nil: break
        }
    }

    /// ⌘↵ — an answer becomes the query, an entry on disk is revealed.
    func secondary(at selection: Int) -> Bool {
        if case .calc(let result) = row(at: selection) {
            return core.calculatorCoordinator.putAnswerInSearchBar(result)
        }
        guard let app = entry(at: selection), app.canRevealInFinder else { return false }
        core.launcherCoordinator.showInFinder(app)
        return true
    }

    private func runningApplication(at selection: Int) -> AppEntry? {
        guard let app = entry(at: selection), app.kind == .application,
            core.runningApps.isRunning(app)
        else { return nil }
        return app
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        if shortcut == .toggleFavorite { return toggleFavorite(at: selection) }
        switch shortcut {
        case .quit, .forceQuit: return quit(at: selection, force: shortcut == .forceQuit)
        case .restart: return restart(at: selection)
        case .edit: return editItem(at: selection)
        case .copyPath: return copyQuicklink(at: selection)
        case .copyFile: return copyDeepLink(at: selection)
        case .favoriteSlot(let index): return launchFavorite(at: index)
        case .copyCalculation: return copyCalculation(at: selection)
        default: return false
        }
    }

    private func copyQuicklink(at selection: Int) -> Bool {
        guard let app = entry(at: selection), app.kind == .quicklink,
            let quicklink = quicklink(for: app)
        else { return false }
        core.quicklinkCoordinator.copyQuicklink(id: quicklink.id)
        return true
    }

    private func copyDeepLink(at selection: Int) -> Bool {
        guard let app = entry(at: selection),
            let deepLink = core.launcherCoordinator.deepLink(for: app)
        else { return false }
        core.launcherCoordinator.copyDeepLink(deepLink)
        return true
    }

    private func copyCalculation(at selection: Int) -> Bool {
        guard case .calc(let result) = row(at: selection), result.isActionable else { return false }
        core.calculatorCoordinator.copyCalculationWithExpression(result)
        return true
    }

    /// ⌃⇧Q or ⌃⌥⇧Q — the screen owns the chord, but only a running app has anything to quit.
    private func quit(at selection: Int, force: Bool) -> Bool {
        guard let app = runningApplication(at: selection) else { return false }
        core.launcherCoordinator.quit(app, force: force)
        return true
    }

    /// ⌘R — mirrors the Restart Application row.
    private func restart(at selection: Int) -> Bool {
        guard let app = runningApplication(at: selection) else { return false }
        core.launcherCoordinator.restart(app)
        return true
    }

    private func editItem(at selection: Int) -> Bool {
        guard let entry = entry(at: selection) else { return false }
        switch entry.kind {
        case .customCommand:
            guard let command = core.customCommands.command(entryID: entry.id) else { return false }
            core.customCommandCoordinator.editCustomCommand(command)
        default: return false
        }
        return true
    }

    /// The highlight stays in Favorites: the top on add, the neighbour above on remove.
    private func toggleFavorite(at selection: Int) -> Bool {
        guard let row = row(at: selection), row.favoriteKey != nil else { return false }
        let removed = favoriteIndex(of: row)
        switch row {
        case .entry(let entry): favorites.toggle(entry)
        default: return false
        }
        // A typed query pins no favorites, so nothing moved and the highlight stays.
        guard snapshot.hasEmptyQuery else { return true }
        selectFavorite(at: removed.map { $0 - 1 } ?? 0)
        return true
    }

    /// ⌘1–⌘9/⌘0 — launch a favorite by position, in either palette size.
    private func launchFavorite(at index: Int) -> Bool {
        guard pinnedFavorites.indices.contains(index) else { return false }
        activate(at: index + (leadCard == nil ? 0 : 1))
        return true
    }

    /// ⌥⌘↑/↓ — swap with the neighbouring favorite; the ends of the section have nowhere to go.
    func moveFavorite(_ delta: Int, at selection: Int) -> Bool {
        guard let row = row(at: selection), let index = favoriteIndex(of: row) else { return false }
        let target = index + delta
        guard pinnedFavorites.indices.contains(target) else { return false }
        favorites.exchange(pinnedFavorites[index].preferenceKey, with: pinnedFavorites[target].preferenceKey)
        follow(row)
        return true
    }

    /// The ends drop the move they can't run; both rows call back here, never drifting.
    private func favoriteActions(
        for row: Row, at selection: Int
    )
        -> FavoriteActions
    {
        let index = favoriteIndex(of: row)
        return FavoriteActions(
            isFavorite: row.favoriteKey.map(favorites.keys.contains) ?? false,
            canMoveUp: index.map { $0 > 0 } ?? false,
            canMoveDown: index.map { $0 < pinnedFavorites.count - 1 } ?? false,
            toggle: { _ = toggleFavorite(at: selection) },
            move: { _ = moveFavorite($0, at: selection) })
    }

    private func favoriteIndex(of row: Row) -> Int? {
        pinnedFavorites.firstIndex { $0.id == row.id }
    }

    /// The list reorders under an action; keep the highlight and the scroll on the row that moved.
    private func follow(_ row: Row) {
        guard let index = reorderedEntryRows().firstIndex(of: row) else { return }
        select(row: index)
    }

    private func selectFavorite(at index: Int) {
        let count = reorderedFavorites(in: reorderedResults()).count
        select(row: min(max(index, 0), max(count - 1, 0)))
    }

    /// Re-read the order the change just invalidated; this warms the key the next render reads.
    private func reorderedResults() -> AppIndex.Results {
        appIndex.orderedResults(
            query: vm.query, visibility: visibility, favorites: favorites, hotKeys: core.hotKeys)
    }

    private func reorderedEntryRows() -> [Row] {
        let ordered = reorderedResults()
        let pinned = reorderedFavorites(in: ordered)
        return pinned.map(Row.entry) + ordered.entries.dropFirst(ordered.favoriteCount).map(Row.entry)
    }

    private func reorderedFavorites(in ordered: AppIndex.Results) -> [AppEntry] {
        Array(ordered.entries.prefix(ordered.favoriteCount))
    }

    private func select(row index: Int) {
        vm.selection = index + (leadCard == nil ? 0 : 1)
        scrollToFollow()
    }

    /// The sample `openActions` takes; only an app row can ever carry the running-only actions.
    func isRunning(at selection: Int) -> Bool {
        guard let app = entry(at: selection) else { return false }
        return core.runningApps.isRunning(app)
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(content(selection: selection, scroll: scroll))
    }

    @ViewBuilder
    private func content(selection: Int, scroll: ScrollIntent) -> some View {
        LauncherList(
            rows: snapshot.display,
            firstRowID: rows.first?.id,
            selectedRowID: row(at: selection)?.id,
            scroll: scroll,
            cardSelected: isCardSelected(selection),
            onActivateCard: {
                vm.selection = 0
                activate(at: 0)
            },
            onCardActions: {
                guard hasPrimaryAction(at: 0) else { return }
                vm.selection = 0
                openActions()
            },
            onActivate: {
                core.launcherCoordinator.launch(
                    $0, searchQuery: vm.query, arguments: core.launcherCoordinator.argumentValues(for: $0))
            },
            onActions: { app in
                if let index = rows.firstIndex(of: .entry(app)) { vm.selection = index }
                openActions()
            },
            onActivateFavorite: { _ = launchFavorite(at: $0) },
            onFavoriteActions: {
                vm.selection = $0 + (leadCard == nil ? 0 : 1)
                openActions()
            },
            onDropped: { core.paletteCoordinator.dragLanded() },
            onActivateFallback: { activate(at: fallbackRow(at: $0)) },
            onFallbackActions: {
                vm.selection = fallbackRow(at: $0)
                openActions()
            }
        )
    }

    /// Fallbacks are the tail of `rows`, so a click maps to its flat index without a search.
    private func fallbackRow(at index: Int) -> Int { rows.count - snapshot.fallbackCount + index }
}
