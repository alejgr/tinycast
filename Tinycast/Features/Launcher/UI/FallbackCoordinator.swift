import Foundation

/// Owns the launcher's fallback section: what it offers for a query, and where running one goes.
@MainActor
final class FallbackCoordinator {
    private let store: FallbackStore
    private let quicklinks: QuicklinkStore
    private let settings: AppSettings
    /// The five destinations a fallback hands its query to; nothing here is this type's own state.
    private unowned let core: AppCore

    init(
        store: FallbackStore, quicklinks: QuicklinkStore, settings: AppSettings,
        core: AppCore
    ) {
        self.store = store
        self.quicklinks = quicklinks
        self.settings = settings
        self.core = core
    }

    private struct Key: Equatable {
        let links: [Quicklink]
        let order: [String]
        let disabled: Set<String>
    }

    private var memo = Memo<Key, [LauncherRows.FallbackEntry]>()

    func entries(for query: String) -> [LauncherRows.FallbackEntry] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty, settings.quicklinksEnabled else { return [] }
        let key = Key(links: quicklinks.quicklinks, order: store.orderedIDs, disabled: store.disabledIDs)
        return memo.value(for: key) {
            let links = key.links.filter { $0.isEnabled && QuicklinkDestination.containsPlaceholder($0.link) }
                .sorted(by: Quicklink.precedes)
            let entries = links.map { LauncherRows.FallbackEntry(fallback: .quicklink($0.id), entry: AppEntry($0)) }
            let byID = Dictionary(uniqueKeysWithValues: entries.map { ($0.fallback, $0) })
            return Fallback.ordered(entries.map(\.fallback), by: key.order).compactMap { fallback in
                key.disabled.contains(fallback.id) ? nil : byID[fallback]
            }
        }
    }

    func run(_ fallback: Fallback, query: String) {
        switch fallback {
        case .builtin(.runShellCommand): core.customCommandCoordinator.runShellCommand(query)
        case .quicklink(let id): core.quicklinkCoordinator.openQuicklink(id: id, filling: query)
        }
    }
}
