import Foundation

@MainActor
final class CustomCommandSettingsFile {
    private let store: CustomCommandStore
    private let shortcuts: HotKeySettingsFile

    init(store: CustomCommandStore, shortcuts: HotKeySettingsFile) {
        self.store = store
        self.shortcuts = shortcuts
    }

    var binding: SettingsFileBinding {
        SettingsFileBinding(.customCommandItems, read: { .array([]) }, write: { [self] in apply($0) })
    }

    private func apply(_ value: SettingsFileJSON) -> [SettingsFileIssue] {
        let key = SettingsFileKey.customCommandItems
        guard let items = value.items else { return [.invalidValue(key)] }

        var records: [CustomCommand] = []
        var bindings: [HotKeySettingsFile.Wanted] = []
        var ids: Set<UUID> = []
        for item in items {
            guard let name = item["name"]?.string, let command = item["command"]?.string,
                let id = (item["id"] ?? .null).customCommandID(named: name), ids.insert(id).inserted,
                let workingDirectory = String?(settingsJSON: item["workingDirectory"] ?? .null),
                let icon = String?(settingsJSON: item["icon"] ?? .null),
                let shortcut = String?(settingsJSON: item["shortcut"] ?? .null),
                let enabled = (item["enabled"] ?? true).bool,
                let shown = (item["showInLauncher"] ?? true).bool,
                let loadsEnv = (item["loadShellEnvironment"] ?? false).bool,
                let showsOutput = (item["showsOutput"] ?? false).bool
            else { return [.invalidValue(key)] }

            records.append(CustomCommand(
                id: id, name: name, command: command, isEnabled: enabled,
                showsInRootSearch: shown, loadsShellEnvironment: loadsEnv,
                showsOutput: showsOutput, workingDirectory: workingDirectory, iconSymbol: icon))
            bindings.append(.init(action: .customCommand(id: id), text: shortcut, label: name))
        }

        do {
            try store.applyFileRecords(records)
        } catch {
            return [.invalidEntry(key, error.localizedDescription)]
        }
        let removed = Set(shortcuts.hotKeys.boundCustomCommandIDs).subtracting(ids)
        for id in removed {
            shortcuts.hotKeys.setBinding(nil, for: .customCommand(id: id))
        }
        return shortcuts.apply(bindings, key: key)
    }
}

private extension SettingsFileJSON {
    func customCommandID(named name: String) -> UUID? {
        if self == .null {
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return SettingsFileIdentity.uuid(for: "custom-command:\(name)")
        }
        return string.flatMap(UUID.init(uuidString:))
    }
}
