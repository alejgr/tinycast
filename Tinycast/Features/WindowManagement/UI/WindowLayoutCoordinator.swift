import AppKit

/// Owns layouts: publication and restoring saved layouts.
@MainActor
final class WindowLayoutCoordinator {
    private let store: WindowLayoutStore
    private let settings: AppSettings
    private let appIndex: AppIndex
    private let paletteCoordinator: PaletteCoordinator
    /// Dialog and message-HUD presentation. Never state this type owns.
    private unowned let core: AppCore
    /// One run at a time: a held shortcut must not stack two passes over the same windows.
    private var run: Task<Void, Never>?

    init(
        store: WindowLayoutStore, settings: AppSettings, appIndex: AppIndex,
        paletteCoordinator: PaletteCoordinator,
        core: AppCore
    ) {
        self.store = store
        self.settings = settings
        self.appIndex = appIndex
        self.paletteCoordinator = paletteCoordinator
        self.core = core
    }

    // MARK: - Feature presence

    func applyWindowLayoutsPresence() {
        let visible = settings.windowManagementEnabled && settings.windowLayoutsShowInLauncher
        appIndex.setWindowLayouts(visible ? store.layouts : [])
    }

    // MARK: - Running

    func runWindowLayout(id: UUID) {
        guard settings.windowManagementEnabled, let layout = store.layout(id: id) else { return }
        // Never restoreFocus: an opened app activates itself, and handing focus back races that.
        if paletteCoordinator.isVisible { paletteCoordinator.hidePalette(restoreFocus: false) }
        let gap = CGFloat(settings.windowGap)
        run?.cancel()
        run = Task { [weak self] in
            let outcome = await WindowLayoutRunner.run(layout, gap: gap)
            await self?.report(outcome, for: layout)
        }
    }

    func prepareForTermination() {
        run?.cancel()
        run = nil
    }

    // MARK: - Reporting

    private func report(_ outcome: WindowLayoutRunner.Outcome, for layout: WindowLayout) async {
        if outcome.isBlockedOnPermission {
            let openSettings = await core.reportFailure(
                title: String(localized: "Tinycast Needs Accessibility Access"),
                message: String(localized: "Arranging windows uses the same permission as pasting."),
                symbol: layout.symbol, recovery: String(localized: "Open Settings"))
            if openSettings { Permissions.openAccessibilitySettings() }
            return
        }
        // Placing windows is its own feedback, so a clean run says nothing at all.
        guard let detail = detail(for: outcome) else { return }
        guard outcome.didAnything else {
            await core.showNotice(
                title: String(localized: "Couldn't Run “\(layout.name)”"), message: detail,
                symbol: layout.symbol, tone: .danger)
            return
        }
        core.showMessage("\(layout.name) — \(detail)", tone: .neutral)
    }

    private func detail(for outcome: WindowLayoutRunner.Outcome) -> String? {
        var parts: [String] = []
        if let skipped = WindowLayoutPlan(placements: [], skipped: outcome.skipped).skippedSummary {
            parts.append(skipped)
        }
        if !outcome.neverAppeared.isEmpty {
            let count = outcome.neverAppeared.count
            parts.append(String(localized: "\(count) apps didn't open"))
        }
        let failed = outcome.openFailures.count
        if failed > 0 {
            parts.append(String(localized: "\(failed) apps couldn't open"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
