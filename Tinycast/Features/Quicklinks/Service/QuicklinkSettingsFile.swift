import Foundation

@MainActor
final class QuicklinkSettingsFile {
    private let store: QuicklinkStore
    private let shortcuts: HotKeySettingsFile

    init(store: QuicklinkStore, shortcuts: HotKeySettingsFile) {
        self.store = store
        self.shortcuts = shortcuts
    }

    var binding: SettingsFileBinding {
        SettingsFileBinding(.quicklinkItems, read: { .array([]) }, write: { [self] in apply($0) })
    }

    private func apply(_ value: SettingsFileJSON) -> [SettingsFileIssue] {
        let key = SettingsFileKey.quicklinkItems
        guard let items = value.items else { return [.invalidValue(key)] }

        var records: [Quicklink] = []
        var bindings: [HotKeySettingsFile.Wanted] = []
        var ids: Set<UUID> = []
        for item in items {
            guard let name = item["name"]?.string, let link = item["link"]?.string,
                let id = (item["id"] ?? .null).quicklinkID(named: name), ids.insert(id).inserted,
                let openWith = String?(settingsJSON: item["openWith"] ?? .null),
                let icon = String?(settingsJSON: item["icon"] ?? .null),
                let shortcut = String?(settingsJSON: item["shortcut"] ?? .null),
                let enabled = (item["enabled"] ?? true).bool,
                let shown = (item["showInLauncher"] ?? true).bool
            else { return [.invalidValue(key)] }

            records.append(Quicklink(
                id: id, name: name, link: link, openWithBundleID: openWith, iconSymbol: icon,
                isEnabled: enabled, showsInRootSearch: shown, createdAt: .distantPast))
            bindings.append(.init(action: .quicklink(id: id), text: shortcut, label: name))
        }

        do {
            try store.applyFileRecords(records)
        } catch {
            return [.invalidEntry(key, error.localizedDescription)]
        }
        let removed = Set(shortcuts.hotKeys.boundQuicklinkIDs).subtracting(ids)
        for id in removed {
            shortcuts.hotKeys.setBinding(nil, for: .quicklink(id: id))
        }
        return shortcuts.apply(bindings, key: key)
    }
}

private extension SettingsFileJSON {
    func quicklinkID(named name: String) -> UUID? {
        if self == .null {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return SettingsFileIdentity.uuid(for: "quicklink:\(name)")
        }
        return string.flatMap(UUID.init(uuidString:))
    }
}
