import Foundation

/// App registration and built-in command preferences from the configuration file.
@MainActor
final class LauncherSettingsFile {
    private typealias Record = LauncherFileFormat.Record

    /// What a section's records are, so every message naming one is a whole sentence.
    private enum Noun {
        case app, command

        func label(_ name: String) -> String {
            switch self {
            case .app: String(localized: "app “\(name)”")
            case .command: String(localized: "command “\(name)”")
            }
        }
    }

    private struct Item {
        let name: String
        let preferenceKey: String
        let action: HotKeyAction?
    }

    private let appIndex: AppIndex
    private let aliases: AliasStore
    private let visibility: VisibilityStore
    private let shortcuts: HotKeySettingsFile

    init(
        appIndex: AppIndex, aliases: AliasStore, visibility: VisibilityStore,
        shortcuts: HotKeySettingsFile
    ) {
        self.appIndex = appIndex
        self.aliases = aliases
        self.visibility = visibility
        self.shortcuts = shortcuts
    }

    func appsBinding(for key: SettingsFileKey) -> SettingsFileBinding {
        SettingsFileBinding(
            key,
            read: { [self] in
                let spelling = shortcuts.spelling
                let records = appIndex.registeredAppIDs.sorted().map {
                    (name: $0, record: record(of: app($0), spelling))
                }
                return LauncherFileFormat.json(records)
            },
            write: { [self] json in
                guard let decoded = LauncherFileFormat.records(from: json, current: { _ in Record() })
                else { return [.invalidValue(key)] }
                guard decoded.problems.isEmpty else {
                    return decoded.problems.map { .invalidEntry(key, $0) }
                }

                let registered = Set(decoded.records.keys)
                let updated = registered.union(appIndex.registeredAppIDs).union(shortcuts.hotKeys.boundBundleIDs)
                let issues = apply(decoded.records, to: updated.sorted().map(app), noun: .app, key: key)
                appIndex.setRegisteredApps(registered)
                return issues
            })
    }

    /// The built-in commands `owner` lists; nil is the Commands pane's own.
    func commandsBinding(for key: SettingsFileKey, owner: SettingsTab?) -> SettingsFileBinding {
        let items = CommandID.allCases.filter { $0.owner == owner && !$0.isQueryDriven }.map { id in
            Item(
                name: String(id.rawValue.drop { $0 != ":" }.dropFirst()), preferenceKey: id.rawValue,
                action: id.hotKeyAction)
        }
        return commandBinding(for: key, items: items)
    }

    // MARK: - Bindings

    private func commandBinding(for key: SettingsFileKey, items: [Item]) -> SettingsFileBinding {
        let byName = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0) })
        return SettingsFileBinding(
            key,
            read: { [self] in LauncherFileFormat.json(customized(items)) },
            write: { [self] json in
                let spelling = shortcuts.spelling
                let read = LauncherFileFormat.records(from: json) { name in
                    byName[name].map { record(of: $0, spelling) } ?? Record()
                }
                guard let decoded = read else { return [.invalidValue(key)] }
                let unknown = decoded.records.keys.filter { byName[$0] == nil }.sorted().map {
                    SettingsFileIssue.invalidEntry(
                        key, String(localized: "no command in this section is called “\($0)”"))
                }
                return decoded.problems.map { .invalidEntry(key, $0) } + unknown
                    + apply(decoded.records, to: items, noun: .command, key: key)
            })
    }

    private func app(_ bundleID: String) -> Item {
        Item(name: bundleID, preferenceKey: bundleID, action: .app(bundleID: bundleID))
    }

    private func record(of item: Item, _ spelling: HotKeySpelling) -> Record {
        Record(
            shortcut: item.action.flatMap { shortcuts.text(for: $0, spelling) },
            alias: aliases.alias(for: item.preferenceKey),
            showInLauncher: visibility.isItemVisible(key: item.preferenceKey))
    }

    private func customized(_ items: [Item]) -> [(name: String, record: Record)] {
        let spelling = shortcuts.spelling
        return items.compactMap { item in
            let record = self.record(of: item, spelling)
            return record.isEmpty ? nil : (item.name, record)
        }
    }

    /// An item the records leave out gets the empty one, so a line the file drops clears its row.
    private func apply(
        _ records: [String: Record], to items: [Item], noun: Noun, key: SettingsFileKey
    ) -> [SettingsFileIssue] {
        var issues: [SettingsFileIssue] = []
        var wanted: [HotKeySettingsFile.Wanted] = []
        for item in items {
            let record = records[item.name] ?? Record()
            aliases.setAlias(record.alias ?? "", for: item.preferenceKey)
            visibility.setItemVisible(record.showInLauncher, forKey: item.preferenceKey)
            let label = noun.label(item.name)
            if let action = item.action {
                wanted.append(HotKeySettingsFile.Wanted(action: action, text: record.shortcut, label: label))
            } else if record.shortcut != nil {
                issues.append(.invalidEntry(key, String(localized: "\(label) can't have a shortcut")))
            }
        }
        return issues + shortcuts.apply(wanted, key: key)
    }
}
