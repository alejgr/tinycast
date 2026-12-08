import SwiftUI

struct RootPaletteView: View {
    @Environment(AppCore.self) private var core
    @Environment(PaletteState.self) private var vm
    @Environment(AppIndex.self) private var appIndex
    @Environment(ClipboardStore.self) private var store
    @Environment(FavoritesStore.self) private var favorites
    @Environment(VisibilityStore.self) private var visibility
    @Environment(CalculatorHistoryStore.self) private var calcHistory
    /// Observed so the card re-evaluates when a snapshot lands or consent changes.
    @Environment(CurrencyRateStore.self) private var currencyRates
    @Environment(MenuSearchSession.self) private var menuSearch
    @Environment(WindowSwitchSession.self) private var windowSwitch
    /// Observed so the join card's countdown redraws on the minute boundary.
    @Environment(QuicklinkStore.self) private var quicklinks
    @Environment(AppSettings.self) private var settings
    @Environment(\.metrics) private var metrics
    @FocusState private var searchFocused: Bool
    /// Kept apart from the search field's own focus. See docs/features/palette.md.
    @FocusState private var argumentFocused: String?
    /// Which in-window menu is open; at most one, so the state cannot disagree with itself.
    @State private var openMenu: OpenMenu?
    /// Sampled once by `openActions`, so the running-only rows can't appear while the menu is up.
    @State private var selectionIsRunning = false
    @State private var menuSelection = 0
    /// The argument field whose choices are up, so `menuContent` can rebuild the same menu.
    @State private var argumentOptionsField: String?
    @State private var inputOptions: PopoverMenuContent?
    @State private var menuPanel = MenuPanelController()
    /// The palette's own window, reported by `WindowReader`; the menu hangs off its frame.
    @State private var hostWindow: NSWindow?
    @State private var compactSelection = CompactBarSelection()

    /// Compact vs. full; the source of truth is on `AppCore`, so the two can't disagree.
    private var isCollapsed: Bool { core.paletteCoordinator.paletteIsCollapsed }

    private var renderingOutset: CGFloat { isCollapsed ? Theme.Size.paletteGlassOutset : 0 }

    private var screen: any PaletteScreen {
        switch vm.mode {
        case .launcher:
            return LauncherScreen(
                appIndex: appIndex, favorites: favorites, visibility: visibility,
                core: core, vm: vm, running: selectionIsRunning,
                openActions: openActions, openArgumentOptions: openArgumentOptions,
                scrollToFollow: { vm.scrollIntent = ScrollIntent(kind: .follow) })
        case .quicklinks:
            return QuicklinkListScreen(
                store: quicklinks, core: core, vm: vm, openActions: openActions,
                openArgumentOptions: openArgumentOptions)
        case .menuSearch:
            return MenuSearchScreen(
                session: menuSearch, core: core, vm: vm, openActions: openActions)
        case .switchWindows:
            return WindowSwitchScreen(session: windowSwitch, core: core)
        case .rooms:
            return RoomsScreen(coordinator: core.roomCoordinator, session: core.roomSession, vm: vm)
        case .roomWindows:
            return RoomPickerScreen(
                coordinator: core.roomCoordinator, session: core.roomSession, vm: vm)
        case .customCommandEditor:
            return CustomCommandEditorScreen(
                coordinator: core.customCommandCoordinator, openMenuCorner: menuCorner,
                openInputMenu: openInputOptions)
        case .customCommands:
            return CustomCommandListScreen(
                store: core.customCommands, coordinator: core.customCommandCoordinator,
                vm: vm, metrics: metrics, openActions: openActions)
        case .clipboard:
            return ClipboardScreen(
                store: store, core: core, vm: vm, openActions: openActions,
                scrollToFollow: { vm.scrollIntent = ScrollIntent(kind: .follow) })
        case .calculatorHistory:
            return CalculatorHistoryScreen(
                history: calcHistory, currencyRates: currencyRates, core: core, vm: vm,
                openActions: openActions)
        }
    }

    /// Takes a resolved screen — reaching `rows` costs a list build, so callers resolve it once.
    private func selection(in screen: any PaletteScreen) -> Int {
        vm.clampedSelection(count: screen.rows.count)
    }

    private var menuOpen: Bool { openMenu != nil }

    // MARK: - Popover menu content

    /// The clipboard type filter's rows; activating one is the only way the filter changes.
    private var clipboardFilterContent: PopoverMenuContent {
        PopoverMenuContent(
            items: ClipboardFilter.allCases.enumerated().map { index, filter in
                PopoverMenuItem(
                    title: filter.title, systemImage: filter.systemImage,
                    startsSection: index == 1
                ) {
                    vm.clipboardFilter = filter
                }
            })
    }

    private var appMenuContent: PopoverMenuContent {
        let appName = Bundle.main.appDisplayName
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let title = version.map { "\(appName) v\($0)" } ?? appName
        var items: [PopoverMenuItem] = []
        items.append(
            PopoverMenuItem(
                title: String(localized: "Quit \(appName)"),
                systemImage: "rectangle.portrait.and.arrow.right",
                isDestructive: true
            ) {
                NSApp.terminate(nil)
            })
        return PopoverMenuContent(header: title, items: items)
    }

    /// The one source every menu path addresses rows through, so none can disagree.
    private var menuContent: PaletteMenuContent? {
        switch openMenu {
        case .actions:
            let screen = screen
            return screen.menuContent(
                at: selection(in: screen), searchQuery: ActionMenuSearchQuery(vm.menuQuery),
                menuSelection: $menuSelection,
                onActivate: activateMenuItem)
        case .app:
            let filtered = appMenuContent.matching(ActionMenuSearchQuery(vm.menuQuery))
            return PaletteMenuContent(
                popover: filtered.content, selection: $menuSelection,
                visibleRows: Theme.Size.appMenuVisibleRows,
                search: PopoverMenu.Search(
                    placeholder: String(localized: "Search for actions…"), placement: .bottom),
                onActivate: activateMenuItem, preferredSelection: filtered.bestMatch)
        case .clipboardFilter:
            return headerMenu(
                clipboardFilterContent, width: metrics.size.clipboardFilterMenuWidth)
        case .argumentOptions:
            guard let field = argumentOptionsField,
                let popover = headerAccessory?.optionsMenu(field)
            else { return nil }
            return headerMenu(popover, width: metrics.size.menuWidth)
        case .inputOptions(let corner):
            guard let inputOptions else { return nil }
            let width: CGFloat =
                switch corner {
                case .belowControl(let frame, _): max(metrics.size.formMenuMinimumWidth, frame.width)
                default: metrics.size.formMenuMinimumWidth
                }
            return headerMenu(
                inputOptions, width: width, extraRowsHeight: metrics.size.formMenuExtraRowsHeight)
        case nil: return nil
        }
    }

    var body: some View {
        let screen = isCollapsed ? nil : self.screen
        let count = screen?.rows.count ?? 0
        let hidesSearchField = screen?.hidesSearchField ?? false

        // One header position, so focus survives the swap. See docs/features/palette.md.
        return keyHandlers(
            stateObservers(
                Group {
                    if let screen {
                        SelectionContent(state: vm, count: count) { index in
                            screen.body(selection: index, scroll: vm.scrollIntent)
                        }
                    } else {
                        Color.clear
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    SelectionContent(state: vm, count: count) { index in
                        header(
                            accessory: screen?.headerAccessory(at: index, focus: $argumentFocused),
                            hidesSearchField: hidesSearchField)
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let screen {
                        SelectionContent(state: vm, count: count) { index in
                            bottomBar(
                                pillLabel: screen.primaryActionTitle,
                                showActionGroup: (count > 0 || screen.actsWithoutRows)
                                    && screen.hasPrimaryAction(at: index),
                                formPrimaryShortcut: screen.hidesSearchField && screen.actsWithoutRows,
                                primaryActionEnabled: screen.isPrimaryActionEnabled(at: index),
                                showActions: screen.hasActions(at: index))
                        }
                    }
                }
                // No title bar, so this thin top margin is the only place left to grab the panel.
                .overlay(alignment: .topLeading) { topDragStrip }
                // The menu lives in its own window; this only reports the one to hang it from.
                .background(
                    WindowReader {
                        hostWindow = $0
                        installHeaderArrowHandler(in: $0)
                    }
                )
                // The window's frame is the size source, so the glass and clip stay matched.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(isCollapsed ? .clear : Theme.Colors.panelScrim)
                // Square, as rounded glass feathers its edge; the clip alone cuts a crisp corner.
                .background {
                    Color.clear.glassEffect(isCollapsed ? .identity : .regular, in: Rectangle())
                }
                .overlay {
                    Theme.Colors.dialogDimming
                        .opacity(core.isDimmingPaletteForDialog && !isCollapsed ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .animation(
                    .easeOut(
                        duration: core.isDimmingPaletteForDialog
                            ? Theme.Duration.dialogEnter : Theme.Duration.dialogExit),
                    value: core.isDimmingPaletteForDialog
                )
                // Also the window's shape: without it, macOS shadows the default window outline.
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: isCollapsed ? 0 : metrics.radius.panel, style: .continuous
                    )
                    .inset(by: -renderingOutset)),
                hidesSearchField: hidesSearchField)
        )
        .padding(renderingOutset)
    }

    /// Split from `body` for the same reason `keyHandlers` is: one chain cannot carry them all.
    @ViewBuilder
    private func stateObservers(_ content: some View, hidesSearchField: Bool) -> some View {
        content
            // Every show bumps focusToken so the search field refocuses.
            .onChange(of: vm.focusToken) {
                resetCompactSelection()
                searchFocused = !screen.hidesSearchField
            }
            .onChange(of: vm.isVisible) { resetCompactSelection() }
            .onChange(of: vm.isComposing) {
                if vm.isComposing { resetCompactSelection() }
            }
            .onChange(of: compactCommands) {
                compactSelection.reconcile(commands: compactCommands)
            }
            // A preserved screen re-summons as it was left, so a menu must end with the palette.
            .modifier(PaletteHideObserver { if menuOpen { closeMenus() } })
            .onChange(of: vm.query) {
                resetCompactSelection()
                if vm.collapseQueryLineBreaks() { return }
                land(restoringSelection: true)
                if vm.mode == .menuSearch { menuSearch.filter(vm.query) }
                if vm.mode == .switchWindows { windowSwitch.filter(vm.query) }
            }
            // A narrower list means the old index points at a different row, or at none.
            .onChange(of: vm.clipboardFilter) { land(restoringSelection: true) }
            .onChange(of: vm.mode) {
                vm.clipboardFilter = .all
                if menuOpen { closeMenus() }
                land(restoringSelection: true)
                searchFocused = !screen.hidesSearchField
                if vm.mode != .menuSearch { menuSearch.reset() }
                if vm.mode != .switchWindows { windowSwitch.reset() }
                if vm.mode != .rooms, vm.mode != .roomWindows { core.roomCoordinator.screensDidClose() }
            }
            // `prepare` may change nothing else, so this still lands the list as freshly opened.
            .onChange(of: vm.resetToken) {
                if menuOpen { closeMenus() }
                land()
            }
            // ⌘. arrives as a token rather than a key press. See `PaletteState.pinChordToken`.
            .onChange(of: vm.pinChordToken) { performShortcut(.pin) }
            .onChange(of: vm.queryRewriteToken) {
                if menuOpen { closeMenus() }
                searchFocused = true
                // Next turn, past the refocus that selects all, so typing extends the answer.
                Task { @MainActor in (hostWindow as? PalettePanel)?.moveFieldEditorCaretToEnd() }
            }
            .onChange(of: vm.favoriteSlotToken) {
                if let index = vm.favoriteSlotIndex { performShortcut(.favoriteSlot(index)) }
            }
            // One optional makes "exactly one menu" structural; this only presents it.
            .onChange(of: openMenu) {
                guard menuOpen else { return }
                syncMenuPanel(presenting: true)
            }
            // The hosted tree is its own hierarchy, so the highlight has to be pushed into it.
            .onChange(of: menuSelection) { syncMenuPanel(presenting: false) }
            .onChange(of: vm.menuQuery) { menuQueryChanged() }
            .onDisappear {
                menuPanel.hide()
                (hostWindow as? PalettePanel)?.onHeaderFieldBoundaryArrow = nil
            }
            // The first show builds this view after `prepare`, so no handler saw that reset.
            .onAppear {
                searchFocused = !screen.hidesSearchField
                land()
                focusPendingArgument()
            }
            .modifier(SearchFieldHiding(hidden: hidesSearchField, apply: applySearchFieldHiding))
            // Several paths flip `paletteIsCollapsed`, so resize the window to match.
            .onChange(of: core.paletteCoordinator.paletteIsCollapsed) {
                resetCompactSelection()
                core.paletteCoordinator.syncPaletteSize()
            }
    }

    /// Split from `body`: one chain of this length is past what the type-checker will infer.
    @ViewBuilder
    private func keyHandlers(_ content: some View) -> some View {
        content
            // Repeat included: holding the key keeps stepping, as the bare-key form does.
            .onKeyPress(keys: [.downArrow], phases: [.down, .repeat]) { press in
                if let reorder = movePinnedOrFavorite(1, modifiers: press.modifiers) { return reorder }
                if vm.isControlListOpen { return .ignored }
                if menuOpen {
                    moveMenu(1)
                    return .handled
                }
                // Marked text owns these keys: an IME drives its candidate window with them.
                if vm.isComposing { return .ignored }
                if isCollapsed {
                    if compactSelection.command != nil {
                        activateCompactSelection()
                        return .handled
                    }
                    // The compact bar shows no selection, so Down reveals the list's first row.
                    vm.selection = 0
                    core.paletteCoordinator.expandFromCompact()
                    return .handled
                }
                return moveVertically(1, isRepeat: press.phase == .repeat)
            }
            .onKeyPress(keys: [.upArrow], phases: [.down, .repeat]) { press in
                if let reorder = movePinnedOrFavorite(-1, modifiers: press.modifiers) { return reorder }
                if vm.isControlListOpen { return .ignored }
                if isCollapsed { return .ignored }
                if menuOpen {
                    moveMenu(-1)
                    return .handled
                }
                if vm.isComposing { return .ignored }
                return moveVertically(-1, isRepeat: press.phase == .repeat)
            }
            .onKeyPress(keys: [.leftArrow], phases: [.down, .repeat]) { press in
                if vm.isControlListOpen { return .ignored }
                if menuOpen { return .handled }
                if vm.isComposing { return .ignored }
                if moveCompactSelection(-1, modifiers: press.modifiers) { return .handled }
                return moveHorizontally(-1) ? .handled : .ignored
            }
            .onKeyPress(keys: [.rightArrow], phases: [.down, .repeat]) { press in
                if vm.isControlListOpen { return .ignored }
                if menuOpen { return .handled }
                if vm.isComposing { return .ignored }
                if moveCompactSelection(1, modifiers: press.modifiers) { return .handled }
                return moveHorizontally(1) ? .handled : .ignored
            }
            // Plain ↵ runs an open menu's row or non-form selection; ⌘↵ submits forms.
            .onKeyPress(keys: [.return, KeyEquivalent("\u{3}")], phases: .down) { press in
                let command = press.modifiers.contains(.command)
                let option = press.modifiers.contains(.option)
                if menuOpen, !command, !option {
                    activateMenuItem(menuSelection)
                    return .handled
                }
                if isCollapsed, !command, !option {
                    guard !vm.isComposing, !vm.isControlListOpen else { return .ignored }
                    activateCompactSelection()
                    return .handled
                }
                if vm.mode.isNativeEditor { return .ignored }
                let screen = screen
                guard command || option else {
                    guard !vm.isComposing else { return .ignored }
                    // The fallback for a hidden-field screen with no control focused to answer.
                    let answersWithoutFocus = screen.hidesSearchField && screen.rows.isEmpty
                    guard searchFocused || answersWithoutFocus else { return .ignored }
                    activateSelection()
                    return .handled
                }
                let selection = selection(in: screen)
                if command, press.modifiers.contains(.control), screen.tertiary(at: selection) {
                    return .handled
                }
                if command, press.modifiers.contains(.shift),
                    screen.perform(.copyCalculation, at: selection)
                {
                    return .handled
                }
                if command { return screen.secondary(at: selection) ? .handled : .ignored }
                return screen.pasteKeepingWindowOpen(at: selection) ? .handled : .ignored
            }
            .onKeyPress(.escape) {
                // An open control list owns Escape before the palette beneath it.
                if vm.isControlListOpen { return .ignored }
                if vm.isComposing, !menuOpen { return .ignored }
                switch PaletteEscapeAction.resolve(
                    menuOpen: menuOpen, menuQuery: vm.menuQuery,
                    argumentFocused: argumentFocused != nil, query: vm.query, mode: vm.mode,
                    canGoBack: vm.canGoBack,
                    behavior: settings.escapeKeyBehavior,
                    compactRootExpanded: settings.compactMode && vm.mode == .launcher && !isCollapsed)
                {
                case .clearMenuQuery, .closeMenu:
                    escapeMenu()
                case .leaveArgumentField:
                    returnFocusToSearchField()
                case .clearQuery:
                    if settings.compactMode, vm.mode == .launcher { vm.forceExpanded = true }
                    vm.query = ""
                case .goBack:
                    goBack()
                case .collapsePalette:
                    vm.forceExpanded = false
                    resetCompactSelection()
                case .hidePalette:
                    core.paletteCoordinator.hidePalette()
                    if settings.escapeKeyBehavior == .closeAndPopToRoot {
                        core.paletteCoordinator.popToRootNow()
                    }
                }
                return .handled
            }
            .onKeyPress(keys: [.tab], phases: .down) { press in
                // ⇥ inside an open list belongs to the list, not to the form's field order.
                if vm.isControlListOpen || menuOpen { return .handled }
                if vm.isComposing { return .ignored }
                advanceTabFocus(backwards: press.modifiers.contains(.shift))
                return .handled
            }
            .onKeyPress(phases: .down) { press in
                guard press.modifiers.contains(.command),
                    ASCIIKeyboardLayout.matches(press.key, character: "k")
                else { return .ignored }
                // A control's open list owns the screen, so a second panel may never open over it.
                guard !vm.isControlListOpen else { return .handled }
                // The Actions menu has no anchor in the compact bar, so swallow ⌘K there.
                guard !isCollapsed else { return .handled }
                let screen = screen
                let count = screen.rows.count
                guard count > 0 || screen.actsWithoutRows else { return .handled }
                let index = vm.clampedSelection(count: count)
                guard screen.hasPrimaryAction(at: index), screen.hasActions(at: index) else { return .handled }
                toggleActions()
                return .handled
            }
            // The screen answers row chords; a bare backspace is intercepted in `sendEvent`.
            .onKeyPress(phases: .down) { press in
                let isDeleteKey = press.key == .delete || press.key == .deleteForward
                if isDeleteKey, menuOpen { return .handled }
                guard
                    let shortcut = PaletteShortcut.resolve(
                        command: press.modifiers.contains(.command),
                        shift: press.modifiers.contains(.shift),
                        option: press.modifiers.contains(.option),
                        control: press.modifiers.contains(.control),
                        isDeleteKey: isDeleteKey,
                        matches: { ASCIIKeyboardLayout.matches(press.key, character: $0) })
                else { return .ignored }
                guard !shortcut.requiresExpanded || !isCollapsed else { return .ignored }
                let screen = screen
                guard screen.perform(shortcut, at: selection(in: screen)) else { return .ignored }
                if shortcut.closesMenu, menuOpen { closeMenus() }
                return .handled
            }
            // Never gated on the rows: an over-narrow filter empties them, and this is the way out.
            .onKeyPress(phases: .down) { press in
                guard press.modifiers.contains(.command),
                    ASCIIKeyboardLayout.matches(press.key, character: "p")
                else { return .ignored }
                return performFilterAction() ? .handled : .ignored
            }
    }

    private var topDragStrip: some View {
        Color.clear
            // Compact, it stops at the capsule, so a button keeps its whole press.
            .frame(width: compactCapsuleWidth, height: metrics.size.headerPadding)
            .windowDraggable(settings.paletteDraggable, onBegan: beginDrag, onEnded: endDrag)
    }

    /// A header sliver nothing occupies — safe to drag; the search field handles its own.
    private func headerGutter(width: CGFloat) -> some View {
        Color.clear
            .frame(width: width)
            .windowDraggable(settings.paletteDraggable, onBegan: beginDrag, onEnded: endDrag)
    }

    private func beginDrag() { core.paletteCoordinator.beginPaletteDrag() }
    private func endDrag() { core.paletteCoordinator.endPaletteDrag() }

    /// A command can push a Form over its own list, which takes the keyboard mid-session.
    private func applySearchFieldHiding(_ hidden: Bool) {
        searchFocused = !hidden
        if hidden { vm.query = "" }
    }

    private func header(accessory: PaletteHeaderAccessory?, hidesSearchField: Bool) -> some View {
        headerBar(accessory: accessory, hidesSearchField: hidesSearchField)
            // The field stops where the capsule will, so it never runs under a button.
            .frame(width: compactCapsuleWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Behind the row, which a glass container would otherwise paint over.
            .background(alignment: .topLeading) {
                if isCollapsed {
                    CompactBar(
                        commands: compactCommands, selection: compactSelection.command,
                        onRun: runCompactCommand, onSettled: { hostWindow?.invalidateShadow() })
                }
            }
            // Next turn, once the show's `land()` and search refocus are done, so neither undoes it.
            .onChange(of: vm.pendingArgumentEntryID) {
                Task { @MainActor in focusPendingArgument() }
            }
            .onChange(of: argumentFocused) { _, field in vm.noteEditingField(field != nil) }
    }

    private var compactCommands: [CommandID] {
        settings.compactBarCommands.filter(appIndex.isCommandEnabled)
    }

    private func resetCompactSelection() {
        compactSelection.command = nil
    }

    private func moveCompactSelection(_ step: Int, modifiers: EventModifiers = []) -> Bool {
        guard isCollapsed, vm.query.isEmpty, !vm.isComposing, !menuOpen,
            !vm.isControlListOpen,
            modifiers.isDisjoint(with: [.command, .control, .option, .shift])
        else { return false }
        compactSelection.move(by: step, commands: compactCommands)
        return true
    }

    private func activateCompactSelection() {
        guard let command = compactSelection.command else { return }
        runCompactCommand(command)
    }

    private func runCompactCommand(_ command: CommandID) {
        guard isCollapsed, vm.isVisible, compactCommands.contains(command) else { return }
        withTransaction(\.disablesAnimations, true) {
            core.launcherCoordinator.runCommand(command)
        }
    }

    /// Where the compact capsule ends beside its buttons; nil while expanded.
    private var compactCapsuleWidth: CGFloat? {
        guard isCollapsed else { return nil }
        return CompactBarGeometry(metrics: metrics, count: compactCommands.count)
            .capsuleWidth(revealed: true)
    }

    private func headerBar(accessory: PaletteHeaderAccessory?, hidesSearchField: Bool) -> some View {
        let prompt = accessory?.placement == .afterQuery ? "" : vm.mode.placeholder
        let width = hidesSearchField ? nil : accessory.map { searchFieldWidth(for: $0, prompt: prompt) }
        return HStack(alignment: .center, spacing: 0) {
            // Matches the list rows and section headers' own indent below.
            headerGutter(width: metrics.spacing.md * 2)
            // Every sub-screen leaves the same way, so the slot reads the same on all of them.
            if vm.mode != .launcher {
                HeaderBackButton(help: backHelp, action: goBack)
            } else {
                Image(systemName: vm.mode.systemImage)
                    .font(metrics.typography.headerIcon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: metrics.size.headerIconSlot)
                    .windowDraggable(settings.paletteDraggable, onBegan: beginDrag, onEnded: endDrag)
            }
            // slot + xl equals a row's icon + lg, so the query starts where the row titles do.
            headerGutter(width: metrics.spacing.xl)
            // One structural position: a field inside a branch loses first responder when it flips.
            headerField(prompt: prompt, width: width, hidden: hidesSearchField)
                .simultaneousGesture(TapGesture().onEnded { resetCompactSelection() })
            if let accessory {
                accessory.view
                // Given room last: at the default priority it would split it with the field.
                Spacer(minLength: 0).layoutPriority(-1)
            }
            if !isCollapsed, vm.mode == .clipboard {
                headerGutter(width: metrics.spacing.md)
                ClipboardFilterButton(
                    filter: vm.clipboardFilter, isOpen: openMenu == .clipboardFilter,
                    action: toggleClipboardFilter)
            }
            // The slack above and below, so the pill stays concentric with the capsule.
            headerGutter(width: isCollapsed ? metrics.size.headerPadding : metrics.spacing.md * 2)
        }
        // Identical metrics in both states, so typing can't move the search bar.
        .frame(height: metrics.size.headerHeight)
        .padding(.top, metrics.size.headerPadding)
        .padding(.bottom, isCollapsed ? metrics.size.headerPadding : 0)
        .frame(maxWidth: .infinity)
    }

    /// Whichever screen offers one; the compact bar has no room for it.
    private var headerAccessory: PaletteHeaderAccessory? {
        guard !isCollapsed else { return nil }
        let screen = screen
        return screen.headerAccessory(at: selection(in: screen), focus: $argumentFocused)
    }

    /// The field, kept mounted and hidden rather than swapped: a branch would tear its editor down.
    private func headerField(prompt: String, width: CGFloat?, hidden: Bool) -> some View {
        searchField(prompt: prompt, hidden: hidden)
            .frame(minWidth: width.map { min($0, metrics.size.searchFieldMinWidth) }, maxWidth: width)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
            .onChange(of: hidden) { _, hidden in
                if hidden { vm.searchFieldFrame = .zero }
            }
    }

    /// Capped to keep the strip on screen; empty, it measures the prompt so the strip follows it.
    private func searchFieldWidth(for accessory: PaletteHeaderAccessory, prompt: String) -> CGFloat {
        let font = metrics.typography.searchFieldNSFont
        let text = vm.query.isEmpty ? prompt : vm.query
        let typed = (text as NSString).size(withAttributes: [.font: font]).width
        let chrome = metrics.size.headerIconSlot + metrics.spacing.md * 3 + metrics.spacing.xl
        let room = metrics.size.panelWidth - accessory.width - chrome
        // +3pt so the caret sits after the last glyph rather than on top of it.
        return min(
            max(typed + metrics.scaled(3), metrics.scaled(18)),
            max(room, metrics.size.searchFieldMinWidth))
    }

    /// The one search field — empty it's a drag handle, and any text hands every press to editing.
    private func searchField(prompt: String, hidden: Bool) -> some View {
        @Bindable var vm = vm
        return TextField("", text: $vm.query)
            .textFieldStyle(.plain)
            .font(metrics.typography.searchField)
            .tint(Theme.Colors.textPrimary)
            .focused($searchFocused)
            // Fills the row's height, so there's no gap above it for topDragStrip to meet.
            .frame(maxHeight: .infinity)
            .background(alignment: .leading) {
                // An IME's marked text leaves `query` empty, so the placeholder would overlap it.
                if vm.query.isEmpty, !vm.isComposing {
                    Text(prompt)
                        .font(metrics.typography.searchField)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        // Never a click target: tapping the placeholder must still land the caret.
                        .allowsHitTesting(false)
                }
            }
            // The prompt used to carry this; without it the field would be unlabelled.
            .accessibilityLabel(Text(prompt))
            // Never branches on query — that tore down the field editor mid-keystroke once.
            .overlay {
                if settings.paletteDraggable {
                    EmptyFieldDragHandle(
                        // Marked text leaves `query` empty, and composing it is still editing.
                        isEmpty: vm.query.isEmpty && !vm.isComposing,
                        onBegan: beginDrag, onEnded: endDrag,
                        // A press that never moved was aimed at the field the handle covers.
                        onClick: { searchFocused = true })
                }
            }
            // The panel resolves the pointer against this rather than hit-testing for the field.
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                // A hidden field takes no caret, so it claims no I-beam region either.
                vm.searchFieldFrame = hidden ? .zero : $0
            }
    }

    private func bottomBar(
        pillLabel: String, showActionGroup: Bool, formPrimaryShortcut: Bool,
        primaryActionEnabled: Bool, showActions: Bool
    ) -> some View {
        // Floating controls, no bar; the edge dissolve ghosts the rows passing beneath.
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                appMenuButton
            }
            if showActionGroup {
                actionGroup(
                    pillLabel: pillLabel, formPrimaryShortcut: formPrimaryShortcut,
                    primaryActionEnabled: primaryActionEnabled,
                    showActions: showActions
                )
                .fixedSize()
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .frame(height: metrics.size.bottomBarHeight)
        .frame(maxWidth: .infinity)
    }

    private var appMenuButton: some View {
        MenuCircleButton {
            if openMenu == .app { closeMenus() } else { open(.app, highlighting: 0) }
        }
    }

    private func actionGroup(
        pillLabel: String, formPrimaryShortcut: Bool, primaryActionEnabled: Bool, showActions: Bool
    ) -> some View {
        HStack(spacing: 2) {
            BarButton(action: activateSelection) {
                HStack(spacing: metrics.spacing.sm) {
                    Text(pillLabel)
                        .font(metrics.typography.bar)
                        .foregroundStyle(.primary)
                    if formPrimaryShortcut {
                        HStack(spacing: metrics.spacing.xxs) {
                            KeyCapChip(text: "⌘", style: .outline)
                            KeyCapChip(text: "↵", style: .outline)
                        }
                    } else {
                        KeyCapChip(text: "↵", style: .outline)
                    }
                }
            }
            .disabled(!primaryActionEnabled)
            if showActions {
                BarButton(action: toggleActions) {
                    HStack(spacing: metrics.spacing.sm) {
                        Text("Actions")
                            .font(metrics.typography.bar)
                            .foregroundStyle(Theme.Colors.textSecondary)
                        HStack(spacing: metrics.spacing.xxs) {
                            KeyCapChip(text: "⌘", style: .outline)
                            KeyCapChip(text: "K", style: .outline)
                        }
                    }
                }
            }
        }
        .padding(metrics.spacing.xs)
        .frosted(in: Capsule())
    }

    /// The one path opening the Actions menu, sampling the state its rows depend on.
    private func openActions() {
        let launcher = screen as? LauncherScreen
        selectionIsRunning = launcher.map { $0.isRunning(at: selection(in: $0)) } ?? false
        open(.actions, highlighting: 0)
    }

    private func toggleActions() {
        if openMenu == .actions {
            closeMenus()
        } else {
            openActions()
        }
    }

    /// Opens on the active filter, so the current value is the highlighted row like a pop-up's.
    private func toggleClipboardFilter() {
        if openMenu == .clipboardFilter {
            closeMenus()
            return
        }
        let active = ClipboardFilter.allCases.firstIndex(of: vm.clipboardFilter) ?? 0
        open(.clipboardFilter, highlighting: active)
    }

    private func performFilterAction() -> Bool {
        switch PaletteFilterAction.resolve(collapsed: isCollapsed, mode: vm.mode) {
        case .clipboardFilter: toggleClipboardFilter()
        case .ignored: return false
        }
        return true
    }

    /// Every header menu states its own width, so resizing one never moves another.
    private func headerMenu(
        _ popover: PopoverMenuContent, width: CGFloat, extraRowsHeight: CGFloat = 0
    ) -> PaletteMenuContent {
        let filtered = popover.matching(ActionMenuSearchQuery(vm.menuQuery))
        return PaletteMenuContent(
            popover: filtered.content, selection: $menuSelection, width: width,
            search: PopoverMenu.Search(placeholder: String(localized: "Search…"), placement: .top),
            onActivate: activateMenuItem, preferredSelection: filtered.bestMatch,
            extraRowsHeight: extraRowsHeight)
    }

    /// Every open path lands here, so the highlight is always stated rather than left behind.
    private func open(_ menu: OpenMenu, highlighting row: Int) {
        vm.menuQuery = ""
        menuSelection = row
        vm.noteMenuPresentation()
        openMenu = menu
        vm.menuOpen = true
    }

    private func closeMenus() {
        menuPanel.hide()
        if menuOpen { searchFocused = !screen.hidesSearchField }
        openMenu = nil
        argumentOptionsField = nil
        inputOptions = nil
        vm.menuQuery = ""
        // Stated here rather than mirrored later: the window delegate reads it during this turn.
        vm.menuOpen = false
    }

    private func openInputOptions(
        _ content: PopoverMenuContent, corner: MenuPanelCorner, selection: Int
    ) {
        inputOptions = content
        open(.inputOptions(corner), highlighting: selection)
    }

    private func menuQueryChanged() {
        guard menuOpen, let content = menuContent else { return }
        let next =
            content.preferredSelection
            ?? (0..<content.rowCount).first(where: content.isSelectable) ?? 0
        if next != menuSelection { menuSelection = next }
        syncMenuPanel(presenting: false)
    }

    private func syncMenuPanel(presenting: Bool) {
        guard let content = menuContent, let corner = menuCorner else {
            menuPanel.hide()
            return
        }
        let view = content.view(corner)
        if presenting, let hostWindow {
            menuPanel.show(
                view, corner: corner, parent: hostWindow, core: core,
                onKeyDown: handleMenuPanelKey, onDismiss: closeMenus)
        } else {
            menuPanel.update(view, corner: corner, core: core)
        }
    }

    private func handleMenuPanelKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags
        let navigationModifiers = modifiers.intersection([.command, .control, .option, .shift])
        if event.charactersIgnoringModifiers == "\u{1B}" {
            escapeMenu()
            return true
        }
        if vm.mode.isNativeEditor,
            (hostWindow as? PalettePanel)?.onCommandShortcut?(event) == true
        {
            return true
        }
        switch event.specialKey {
        case .some(.downArrow) where navigationModifiers.isEmpty:
            moveMenu(1)
            return true
        case .some(.upArrow) where navigationModifiers.isEmpty:
            moveMenu(-1)
            return true
        case .some(.carriageReturn), .some(.enter):
            let screen = screen
            let selection = selection(in: screen)
            if modifiers.contains([.command, .control]), screen.tertiary(at: selection) { return true }
            if modifiers.contains([.command, .shift]),
                screen.perform(.copyCalculation, at: selection)
            {
                return true
            }
            if modifiers.contains(.command) { return screen.secondary(at: selection) }
            if modifiers.contains(.option) {
                return screen.pasteKeepingWindowOpen(at: selection)
            }
            activateMenuItem(menuSelection)
            return true
        case .some(.tab), .some(.backTab):
            return true
        default:
            break
        }

        guard !modifiers.isDisjoint(with: [.command, .control]) else { return false }
        let character =
            ASCIIKeyboardLayout.character(for: event)?.lowercased()
            ?? event.charactersIgnoringModifiers?.lowercased()
        if modifiers.contains(.control) {
            if character == "n" {
                moveMenu(1)
                return true
            }
            if character == "p" {
                moveMenu(-1)
                return true
            }
        }
        if modifiers.contains(.command), character == "k" {
            toggleActions()
            return true
        }
        if modifiers.contains(.command), character == "p", performFilterAction() { return true }
        if let shortcut = PaletteShortcut.resolve(
            command: modifiers.contains(.command), shift: modifiers.contains(.shift),
            option: modifiers.contains(.option), control: modifiers.contains(.control),
            isDeleteKey: false, matches: { character == String($0).lowercased() })
        {
            let screen = screen
            guard screen.perform(shortcut, at: selection(in: screen)) else { return false }
            if shortcut.closesMenu { closeMenus() }
            return true
        }
        if modifiers.contains(.command),
            (hostWindow as? PalettePanel)?.onCommandShortcut?(event) == true
        {
            return true
        }
        return false
    }

    private func escapeMenu() {
        if vm.menuQuery.isEmpty {
            closeMenus()
        } else {
            vm.menuQuery = ""
        }
    }

    /// An action can remove the last visible pin; never leave an invisible menu owning input.
    private func refreshActionsMenu() {
        guard openMenu == .actions else { return }
        guard menuContent != nil else {
            closeMenus()
            return
        }
        syncMenuPanel(presenting: false)
    }

    private var menuCorner: MenuPanelCorner? {
        switch openMenu {
        case .app: .bottomLeading
        case .actions: .bottomTrailing
        case .argumentOptions: .belowHeaderTrailing
        case .inputOptions(let corner): corner
        case .clipboardFilter: .belowHeaderTrailing
        case nil: nil
        }
    }

    // MARK: - Actions

    /// Every reset lands here, so handlers that fire together agree in whatever order they run.
    private func land(restoringSelection: Bool = false) {
        let restored = restoringSelection ? vm.restoredSelection : nil
        let landing = restored.map { min($0, max(screen.rows.count - 1, 0)) } ?? screen.landingSelection
        vm.selection = landing
        vm.scrollIntent = ScrollIntent(kind: restored != nil ? .follow : landing == 0 ? .top : .center)
    }

    private func moveVertically(_ delta: Int, isRepeat: Bool) -> KeyPress.Result {
        let screen = screen
        let count = screen.rows.count
        let current = vm.clampedSelection(count: count)
        guard !screen.ownsVerticalKeys(at: current) else { return .ignored }
        if argumentFocused != nil { returnFocusToSearchField() }
        guard count > 0 else { return .handled }
        let next = screen.move(delta, axis: .vertical, from: current)
            ?? min(max(current + delta, 0), count - 1)
        guard !isRepeat || next != vm.selection else { return .handled }
        vm.selection = next
        vm.scrollIntent = ScrollIntent(kind: .follow)
        return .handled
    }

    /// ←/→: consumed only by a horizontally navigating screen, else the caret keeps them.
    private func moveHorizontally(_ delta: Int) -> Bool {
        let screen = screen
        guard let next = screen.move(delta, axis: .horizontal, from: selection(in: screen)) else {
            return false
        }
        vm.selection = next
        vm.scrollIntent = ScrollIntent(kind: .follow)
        return true
    }

    /// Claimed whole on the launcher, so a press at an end cannot reach the caret.
    private func movePinnedOrFavorite(
        _ delta: Int, modifiers: SwiftUI.EventModifiers
    ) -> KeyPress.Result? {
        guard modifiers.contains(.command), modifiers.contains(.option), !isCollapsed else {
            return nil
        }
        if let launcher = screen as? LauncherScreen {
            if launcher.moveFavorite(delta, at: selection(in: launcher)), menuOpen { closeMenus() }
            return .handled
        }
        return nil
    }

    private func moveMenu(_ delta: Int) {
        guard let content = menuContent else { return }
        var row = menuSelection + delta
        while (0..<content.rowCount).contains(row) {
            if content.isSelectable(row) {
                menuSelection = row
                return
            }
            row += delta
        }
    }

    private func activateMenuItem(_ index: Int) {
        guard let content = menuContent, (0..<content.rowCount).contains(index) else { return }
        guard content.isSelectable(index) else { return }
        // Close first: an action opening a window must find the palette key, or nothing hides it.
        closeMenus()
        // A mouse click on a row takes the caret with it; menus close back into the field.
        if argumentFocused == nil, !vm.mode.isNativeEditor { searchFocused = true }
        content.activate(index)
    }

    /// For the chords the panel hands over as tokens, which work while a menu is open.
    private func performShortcut(_ shortcut: PaletteShortcut) {
        let screen = screen
        _ = screen.perform(shortcut, at: selection(in: screen))
    }

    /// A ring hop leaves a step back — except the hop closing the ring on the launcher, its root.
    private func cycleMode() {
        let destination = PaletteTabAction.destination(mode: vm.mode, clipboardEnabled: settings.clipboardEnabled)
        if destination == .launcher {
            vm.mode = .launcher
            vm.resetNavigation()
        } else {
            vm.pushCarryingQuery(mode: destination)
        }
    }

    private func advanceTabFocus(backwards: Bool) {
        let screen = screen
        if screen.tab(at: selection(in: screen), backwards: backwards) { return }
        if let next = screen.tabTarget(from: selection(in: screen), backwards: backwards) {
            vm.selection = next
            vm.scrollIntent = ScrollIntent(kind: .follow)
            return
        }
        guard let accessory = headerAccessory, !accessory.fieldNames.isEmpty else {
            return cycleMode()
        }
        // Read from the local value: a `@FocusState` set in this tick still reads back stale.
        let next = accessory.field(after: argumentFocused, backwards: backwards)
        argumentFocused = next
        searchFocused = next == nil
    }

    /// Right at an inline field's end and Left at its start continue the same ring as Tab.
    private func installHeaderArrowHandler(in window: NSWindow?) {
        guard let panel = window as? PalettePanel else { return }
        panel.onHeaderFieldBoundaryArrow = { boundary in
            if isCollapsed {
                return moveCompactSelection(boundary == .leading ? -1 : 1)
            }
            guard !menuOpen, !vm.isControlListOpen, !isCollapsed,
                let accessory = headerAccessory, !accessory.fieldNames.isEmpty
            else { return false }
            switch boundary {
            case .leading:
                // Query's left edge keeps its normal caret behavior; an argument moves back.
                guard argumentFocused != nil else { return false }
                advanceTabFocus(backwards: true)
            case .trailing:
                advanceTabFocus(backwards: false)
            }
            return true
        }
    }

    /// AppKit selects the whole query as the field editor comes back, which is the wanted reset.
    private func returnFocusToSearchField() {
        argumentFocused = nil
        searchFocused = true
    }

    /// The palette was opened to fill one row's fields, so the caret starts in the first empty one.
    private func focusPendingArgument() {
        guard vm.pendingArgumentEntryID != nil,
            let field = headerAccessory?.firstIncompleteField
        else { return }
        argumentFocused = field
        searchFocused = false
        vm.pendingArgumentEntryID = nil
    }

    /// An `options=` field is chosen from the palette's own menu, never typed into.
    private func openArgumentOptions(_ field: String) {
        guard let accessory = headerAccessory, accessory.optionsMenu(field) != nil else { return }
        argumentFocused = field
        searchFocused = false
        argumentOptionsField = field
        open(.argumentOptions, highlighting: 0)
    }

    /// An extension keeps its own stack, so it can have a step back the palette cannot see.
    private var hasBackStep: Bool {
        vm.canGoBack
    }

    /// Never promises a step the click does not take: a root screen closes rather than backs.
    private var backHelp: String {
        hasBackStep
            ? String(localized: "Esc to go back or ⌘ Esc to go to root search")
            : String(localized: "Esc to close or ⌘ Esc to go to root search")
    }

    private func goBack() {
        if vm.mode == .customCommandEditor {
            core.customCommandCoordinator.cancelCustomCommandEditing()
            return
        }
        if !vm.pop() { core.paletteCoordinator.hidePalette() }
    }

    private func activateSelection() {
        guard !isCollapsed else { return }
        // An unfilled field blocks the launch; focus it instead of acting on a half-typed row.
        if let incomplete = headerAccessory?.firstIncompleteField {
            argumentFocused = incomplete
            searchFocused = false
            return
        }
        let screen = screen
        screen.activate(at: selection(in: screen))
    }

}

private struct SelectionContent<Content: View>: View {
    let state: PaletteState
    let count: Int
    let content: (Int) -> Content

    var body: some View {
        content(state.clampedSelection(count: count))
    }
}

/// The palette's in-window menus. One optional of these is the whole "only one is open" invariant.
private enum OpenMenu: Equatable {
    case actions
    case argumentOptions
    case inputOptions(MenuPanelCorner)
    case app
    case clipboardFilter
}

/// Reads visibility in its own body, so a summon never re-renders the palette's.
private struct PaletteHideObserver: ViewModifier {
    @Environment(PaletteState.self) private var vm
    let onHide: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: vm.isVisible) { _, visible in
            if !visible { onHide() }
        }
    }
}

/// Its own modifier: the palette's body is already at the type-checker's limit.
private struct SearchFieldHiding: ViewModifier {
    let hidden: Bool
    let apply: (Bool) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: hidden) { _, hidden in apply(hidden) }
    }
}

/// The footer's menu circle; hover lives here, so a sweep never re-renders the body.
private struct MenuCircleButton: View {
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Capsule().frame(width: 14, height: 1.5)
                Capsule().frame(width: 8, height: 1.5)
            }
            .foregroundStyle(Theme.Colors.textSecondary)
            .frame(width: metrics.size.menuButton, height: metrics.size.menuButton)
            .background(Circle().fill(hovered ? Theme.Colors.rowHover : Color.clear))
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .frosted(in: Circle())
    }
}

/// Hover state lives here, so lighting the chevron never re-renders the header around it.
private struct HeaderBackButton: View {
    let help: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(metrics.typography.headerIcon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(hovered ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .frame(width: metrics.size.headerIconSlot)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: Theme.Duration.hover), value: hovered)
        .help(help)
    }
}
