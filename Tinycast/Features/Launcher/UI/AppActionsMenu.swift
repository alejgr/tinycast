import SwiftUI

@MainActor
enum AppActionsMenu {
    static func content(
        app: AppEntry, searchQuery: String, core: AppCore, running: Bool,
        favorites: FavoriteActions, onResetRanking: @escaping () -> Void
    ) -> PopoverMenuContent {
        var items = leadingItems(app: app, searchQuery: searchQuery, core: core)
        // A query-driven row lives only for its query, so no preference could outlive it.
        let isPersistent = !CommandCatalog.isQueryDriven(app)
        if isPersistent { items.append(contentsOf: favorites.items) }
        if let deepLink = core.launcherCoordinator.deepLink(for: app) {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Copy Deeplink"), systemImage: "link", shortcut: "⇧⌘C"
                ) {
                    core.launcherCoordinator.copyDeepLink(deepLink)
                })
        }
        if core.launcherRanking.hasRanking(for: app.preferenceKey) {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Reset Ranking"), systemImage: "arrow.counterclockwise"
                ) {
                    onResetRanking()
                })
        }
        if running, app.kind == .application {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Restart Application"), systemImage: "arrow.clockwise",
                    startsSection: true, shortcut: "⌘R"
                ) {
                    core.launcherCoordinator.restart(app)
                })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Quit Application"), systemImage: "power", shortcut: "⌃⇧Q"
                ) {
                    core.launcherCoordinator.quit(app)
                })
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Force Quit Application"), systemImage: "xmark.circle",
                    shortcut: "⌃⌥⇧Q"
                ) {
                    core.launcherCoordinator.quit(app, force: true)
                })
        }
        if app.kind == .quicklink, let quicklink = core.quicklinks.quicklink(entryID: app.id) {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Copy Link"), systemImage: "doc.on.clipboard",
                    startsSection: true, shortcut: "⌃⌘C"
                ) {
                    core.quicklinkCoordinator.copyQuicklink(id: quicklink.id)
                })
        }
        return PopoverMenuContent(header: app.name, items: items)
    }

    private static func leadingItems(
        app: AppEntry, searchQuery: String, core: AppCore
    ) -> [PopoverMenuItem] {
        if app.kind == .customCommand, let command = core.customCommands.command(entryID: app.id) {
            return CustomCommandActionsMenu.leadingItems(
                command: command, coordinator: core.customCommandCoordinator
            ) {
                core.launcherCoordinator.launch(app, searchQuery: searchQuery)
            }
        }
        let primarySymbol =
            switch app.kind {
            case .application, .command: "list.dash.header.rectangle"
            default: "list.bullet.rectangle"
            }
        var items = [
            PopoverMenuItem(
                title: app.kind.descriptor.openVerb.resolved(), systemImage: primarySymbol,
                shortcut: "↵"
            ) { core.launcherCoordinator.launch(app, searchQuery: searchQuery) }
        ]
        if app.canRevealInFinder {
            items.append(
                PopoverMenuItem(
                    title: String(localized: "Show in Finder"), systemImage: "folder", shortcut: "⌘↵"
                ) {
                    core.launcherCoordinator.showInFinder(app)
                })
        }
        return items
    }
}
