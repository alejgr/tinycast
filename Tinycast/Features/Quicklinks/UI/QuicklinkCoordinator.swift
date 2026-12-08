import AppKit

@MainActor
@Observable
final class QuicklinkCoordinator {
    private let store: QuicklinkStore
    private let settings: AppSettings
    private let appIndex: AppIndex
    private let selectionReader: QuicklinkSelectionReader
    private let windowController: PaletteWindowController
    private let paletteCoordinator: PaletteCoordinator
    /// `{clipboard offset=N}` reads the copied text history.
    private let clipboardHistory: @MainActor () -> [String]
    /// Dialogs and the HUD stay owned by the composition root.
    private unowned let core: AppCore

    /// The quicklink whose ⌘↵ override must survive the trip to the header's argument fields.
    private var pendingDefaultAppOverride: UUID?

    init(
        store: QuicklinkStore,
        settings: AppSettings,
        appIndex: AppIndex,
        selectionReader: QuicklinkSelectionReader,
        windowController: PaletteWindowController,
        paletteCoordinator: PaletteCoordinator,
        clipboardHistory: @escaping @MainActor () -> [String],
        core: AppCore
    ) {
        self.store = store
        self.settings = settings
        self.appIndex = appIndex
        self.selectionReader = selectionReader
        self.windowController = windowController
        self.paletteCoordinator = paletteCoordinator
        self.clipboardHistory = clipboardHistory
        self.core = core
    }

    // MARK: - Feature presence

    /// Either switch off means the feature reaches the launcher not at all — rows and commands.
    func applyQuicklinksPresence() {
        let visible = settings.quicklinksEnabled && settings.quicklinksShowInLauncher
        appIndex.setQuicklinks(visible ? store.quicklinks : [])
        let commands: Set<CommandID> = [
            .searchQuicklinks
        ]
        appIndex.setCommandsVisible(commands, settings.quicklinksEnabled)
        appIndex.setCommandsListed(commands, settings.quicklinksShowInLauncher)
    }

    // MARK: - Opening

    /// `values` are the header's argument fields; anything missing sends the row back to them.
    func openQuicklink(
        id: UUID, forcingDefaultApp: Bool = false, values: [String: String] = [:]
    ) {
        guard let quicklink = openableQuicklink(id: id) else { return }
        open(makeAttempt(quicklink, values: values, forcingDefaultApp: forcingDefaultApp))
    }

    /// The only entry that seeds an argument from the selection.
    func openQuicklinkFromHotKey(id: UUID) {
        guard let quicklink = openableQuicklink(id: id) else { return }
        guard !isPrompting(for: quicklink) else { return paletteCoordinator.hidePalette() }
        let attempt = makeAttempt(quicklink, values: [:], forcingDefaultApp: false)
        guard let argument = selectedTextArgument(for: quicklink) else { return open(attempt) }
        guard attempt.context.selection.isEmpty, let app = attempt.copySource else {
            return open(attempt.filling(argument))
        }
        Task {
            guard let copied = await copyingSelection(into: attempt, from: app) else { return }
            open(copied.filling(argument))
        }
    }

    /// The fallback row's query, which fills the first `{argument}` the link still owes.
    func openQuicklink(id: UUID, filling seed: String) {
        guard let quicklink = store.quicklink(id: id) else { return }
        let arguments = QuicklinkTemplate.declaredArguments(in: quicklink.link)
        guard let target = arguments.first(where: { !$0.isOptional }) ?? arguments.first else {
            return openQuicklink(id: id)
        }
        openQuicklink(id: id, values: [target.name: seed])
    }

    private func isPrompting(for quicklink: Quicklink) -> Bool {
        guard paletteCoordinator.isShowing(.quicklinks) else { return false }
        let rows = store.enabled(matching: core.palette.query)
        let selection = core.palette.selection
        return rows.indices.contains(selection) && rows[selection].id == quicklink.id
    }

    private func openableQuicklink(id: UUID) -> Quicklink? {
        guard settings.quicklinksEnabled, let quicklink = store.quicklink(id: id),
            quicklink.isEnabled
        else { return nil }
        return quicklink
    }

    private struct OpenAttempt {
        var quicklink: Quicklink
        var context: QuicklinkTemplate.ExpansionContext
        /// Where a ⌘C may still read the selection from; nil once one has been tried.
        var copySource: NSRunningApplication?
        var values: [String: String]
        var forcingDefaultApp: Bool

        func filling(_ argument: String) -> OpenAttempt {
            let text = context.selection.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return self }
            var attempt = self
            attempt.values[argument] = text
            return attempt
        }
    }

    private func makeAttempt(
        _ quicklink: Quicklink, values: [String: String], forcingDefaultApp: Bool
    ) -> OpenAttempt {
        // With the palette closed a shortcut still reads the selection from wherever the caret is.
        let target =
            windowController.isVisible
            ? windowController.previousApp : QuicklinkSelectionReader.frontmostTarget
        return OpenAttempt(
            quicklink: quicklink,
            context: selectionReader.captureExpansionContext(
                target: target, clipboardHistory: clipboardHistory()),
            copySource: target, values: values, forcingDefaultApp: forcingDefaultApp)
    }

    private func selectedTextArgument(for quicklink: Quicklink) -> String? {
        guard settings.quicklinkPassesSelectedText,
            let first = QuicklinkTemplate.declaredArguments(in: quicklink.link).first,
            first.options.isEmpty
        else { return nil }
        return first.name
    }

    /// Every open ends here, so neither missing values nor an empty selection can be bypassed.
    private func open(_ attempt: OpenAttempt) {
        var attempt = attempt
        let quicklink = attempt.quicklink
        let encoding: QuicklinkTemplate.ValueEncoding =
            QuicklinkDestination.usesURLEncoding(quicklink.link) ? .percentEncoding : .none
        // The override outlives the trip through the fields, so it is honoured on the way back.
        attempt.forcingDefaultApp =
            attempt.forcingDefaultApp || pendingDefaultAppOverride == quicklink.id
        let expansion = QuicklinkTemplate.expand(
            text: quicklink.link, context: attempt.context, userArguments: attempt.values,
            encoding: encoding)
        guard expansion.missingArguments.isEmpty else {
            pendingDefaultAppOverride = attempt.forcingDefaultApp ? quicklink.id : nil
            promptForArguments(quicklink, values: attempt.values)
            return
        }
        pendingDefaultAppOverride = nil
        guard expansion.readsSelection, attempt.context.selection.isEmpty else {
            performQuicklinkOpen(
                quicklink, link: expansion.text, forcingDefaultApp: attempt.forcingDefaultApp)
            return
        }
        // An empty `{selection}` fails rather than opening a search for nothing.
        guard let app = attempt.copySource else { return reportMissingSelection() }
        Task {
            guard let copied = await copyingSelection(into: attempt, from: app) else { return }
            open(copied)
        }
    }

    private func copyingSelection(
        into attempt: OpenAttempt, from app: NSRunningApplication
    ) async -> OpenAttempt? {
        // The palette holds key, so the ⌘C would land in its own search field.
        if windowController.isVisible { paletteCoordinator.hidePalette(restoreFocus: false) }
        var attempt = attempt
        attempt.context.selection = await selectionReader.copySelection(from: app) ?? ""
        attempt.copySource = nil
        guard let quicklink = openableQuicklink(id: attempt.quicklink.id) else { return nil }
        attempt.quicklink = quicklink
        return attempt
    }

    private func reportMissingSelection() {
        core.showMessage(
            Permissions.isAccessibilityTrusted()
                ? String(localized: "Couldn’t get the selected text")
                : String(localized: "Allow Tinycast to use Accessibility in System Settings"),
            tone: .danger)
    }

    /// Search Quicklinks is the one argument surface, so a shortcut missing values lands there.
    private func promptForArguments(_ quicklink: Quicklink, values: [String: String]) {
        paletteCoordinator.showPalette(mode: .quicklinks)
        // After the show: `prepare` runs inside it and would clear everything set beforehand.
        core.palette.selection = store.enabled.firstIndex(of: quicklink) ?? 0
        for (name, value) in values {
            core.palette.commandArguments[PaletteState.argumentKey(quicklink.entryID, name)] = value
        }
        core.palette.pendingArgumentEntryID = quicklink.entryID
    }

    private func performQuicklinkOpen(
        _ quicklink: Quicklink, link: String, forcingDefaultApp: Bool
    ) {
        if windowController.isVisible { paletteCoordinator.hidePalette(restoreFocus: false) }
        // Tinycast's own link stays in-process: chosen here, so it never asks or steals focus.
        if let url = URL(string: link), core.deepLinkCoordinator.handles(url) {
            return core.deepLinkCoordinator.open(url, source: .tinycast)
        }
        let openWith = forcingDefaultApp ? nil : quicklink.openWithBundleID
        Task {
            do throws(QuicklinkLauncher.Failure) {
                try await QuicklinkLauncher.open(
                    link, openWithBundleID: openWith,
                    inNewWindow: settings.quicklinkOpensNewWindow)
            } catch {
                await presentQuicklinkFailure(quicklink, link: link, failure: error)
            }
        }
    }

    private func presentQuicklinkFailure(
        _ quicklink: Quicklink, link: String, failure: QuicklinkLauncher.Failure
    ) async {
        let symbol = quicklink.iconSymbol ?? Quicklink.sfSymbol
        guard let bundleID = failure.missingApplicationBundleID else {
            await core.showNotice(
                title: String(localized: "Couldn’t Open \(quicklink.name)"),
                message: failure.localizedDescription, symbol: symbol, tone: .danger)
            return
        }
        // The only failure with a usable second option, so it offers it rather than dead-ending.
        let name = applicationName(forBundleID: bundleID) ?? bundleID
        guard
            await core.reportFailure(
                title: String(localized: "Couldn’t Open \(quicklink.name)"),
                message: String(localized: "\(name) isn’t installed any more."), symbol: symbol,
                recovery: String(localized: "Open with Default"))
        else { return }
        performQuicklinkOpen(quicklink, link: link, forcingDefaultApp: true)
    }

    private func applicationName(forBundleID bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .flatMap { FileManager.default.displayName(atPath: $0.path) }
    }

    func copyQuicklink(id: UUID) {
        guard let quicklink = openableQuicklink(id: id) else { return }
        paletteCoordinator.hidePalette(restoreFocus: false)
        guard Paster.copyPlainText(quicklink.link) else {
            core.showMessage(String(localized: "Couldn’t copy link"))
            return
        }
        core.showMessage(String(localized: "Link copied"))
    }

    /// Revealing needs a real path, which a template lacks until it expands.
    static func revealablePath(of quicklink: Quicklink) -> String? {
        guard !QuicklinkDestination.containsPlaceholder(quicklink.link),
            case .path(let path)? = QuicklinkDestination.detect(quicklink.link)
        else { return nil }
        return path
    }

    /// False for a link that names no file or folder, leaving ⌘F unhandled.
    @discardableResult
    func showQuicklinkInFinder(_ quicklink: Quicklink) -> Bool {
        guard let path = Self.revealablePath(of: quicklink) else { return false }
        paletteCoordinator.hidePalette(restoreFocus: false)
        AppLauncher.showInFinder(URL(fileURLWithPath: path))
        return true
    }

}
