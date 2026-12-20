import AppKit
import Carbon.HIToolbox
import Foundation
import Observation

@main
@MainActor
struct LauncherSettingsFileTests {
    private static var failures = 0
    private static let chord = HotKeyBinding.combo(
        KeyShortcut(carbonKeyCode: kVK_ANSI_V, carbonModifiers: cmdKey | shiftKey))
    private static let chordText = "cmd+shift+key-\(kVK_ANSI_V)"
    private static let bundleID = "com.example.launcher-file-test"

    static func main() throws {
        testInvalidRecords()
        try testAppRegistration()
        testMovedShortcut()
        try testReloadShortcut()
        try testQuicklinksInTOML()
        try testCustomCommandsInTOML()

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    private static func testReloadShortcut() throws {
        let fixture = Fixture()
        let text = "[general]\nreloadShortcut = \"\(chordText)\"\n"
        let parsed = try SettingsFileFormat.parse(Data(text.utf8), fileExtension: "toml")
        guard let shortcut = parsed.values[.reloadShortcut] else {
            return check("TOML reads the reload shortcut", false)
        }
        let action = HotKeyAction.command(.reloadConfiguration)
        let binding = fixture.shortcuts.binding(
            for: .reloadShortcut, action: action, name: CommandID.reloadConfiguration.name)
        check("the reload shortcut is accepted", binding.write(shortcut).isEmpty)
        check("the reload shortcut registers without conflicts", fixture.shortcuts.commit().isEmpty)
        var dispatched: [CommandID] = []
        fixture.hotKeys.onRunCommand = { dispatched.append($0) }
        let registration = HotKeyCenter.current?.entries[action.defaultsKey]
        check("the reload shortcut registers its chord", registration?.shortcut == chord.shortcut)
        fixture.visibility.setKindEnabled(false, for: .command)
        registration?.onKeyDown(0)
        check("the registered chord dispatches Reload Configuration", dispatched == [.reloadConfiguration])
        let entry = CommandCatalog.makeEntry(.reloadConfiguration)
        check("reload is searchable when built-ins are disabled", fixture.visibility.isVisible(entry))
        check("reload shortcuts work when built-ins are disabled", fixture.visibility.allowsHotKey(action))
    }

    private static func testQuicklinksInTOML() throws {
        let fixture = Fixture()
        let store = QuicklinkStore(fileDriven: true)
        let binding = QuicklinkSettingsFile(store: store, shortcuts: fixture.shortcuts).binding
        let file = """
            [[quicklinks.items]]
            name = "Example"
            link = "https://example.com/doc"
            shortcut = "\(chordText)"
            """
        let parsed = try SettingsFileFormat.parse(Data(file.utf8), fileExtension: "toml")
        guard let items = parsed.values[.quicklinkItems] else { return check("TOML reads quicklinks", false) }
        check("TOML items load into the library", binding.write(items).isEmpty)
        check("the configured shortcut commits", fixture.shortcuts.commit().isEmpty)
        guard let quicklink = store.quicklinks.first else { return check("a link is loaded", false) }
        let action = HotKeyAction.quicklink(id: quicklink.id)
        check("the shortcut belongs to the file record", fixture.hotKeys.binding(for: action) == chord)
        check("rereading the link preserves its identity", binding.write(items).isEmpty && store.quicklinks == [quicklink])
        check("clearing the file list succeeds", binding.write(.array([])).isEmpty)
        check("clearing the file list releases its shortcut", fixture.hotKeys.binding(for: action) == nil)
    }

    private static func testCustomCommandsInTOML() throws {
        let fixture = Fixture()
        let suite = "custom-command-settings-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = CustomCommandStore(defaults: defaults)
        let binding = CustomCommandSettingsFile(store: store, shortcuts: fixture.shortcuts).binding
        let file = """
            [[customCommands.items]]
            name = "Send to Rex"
            command = "/tmp/send-to-rex.sh"
            shortcut = "\(chordText)"
            """
        let parsed = try SettingsFileFormat.parse(Data(file.utf8), fileExtension: "toml")
        guard let items = parsed.values[.customCommandItems] else {
            return check("TOML reads custom commands", false)
        }
        check("TOML custom commands load into the store", binding.write(items).isEmpty)
        check("the custom command shortcut commits", fixture.shortcuts.commit().isEmpty)
        guard let command = store.commands.first else { return check("a custom command is loaded", false) }
        let action = HotKeyAction.customCommand(id: command.id)
        check("the shortcut belongs to the custom command", fixture.hotKeys.binding(for: action) == chord)
        check(
            "rereading preserves custom command identity",
            binding.write(items).isEmpty && store.commands == [command])
        check("clearing custom commands succeeds", binding.write(.array([])).isEmpty)
        check("clearing custom commands releases its shortcut", fixture.hotKeys.binding(for: action) == nil)
    }

    private static func testInvalidRecords() {
        let fixture = Fixture()
        let action = HotKeyAction.command(.clipboardHistory)
        let key = CommandID.clipboardHistory.rawValue
        fixture.hotKeys.setBinding(chord, for: action)
        fixture.aliases.setAlias("ch", for: key)
        fixture.visibility.setItemVisible(false, forKey: key)
        let aliasRevision = fixture.aliases.revision
        let visibilityRevision = fixture.visibility.revision
        let binding = fixture.file.commandsBinding(for: .clipboardCommands, owner: .clipboard)

        let invalid = binding.write(.object(["clipboard-history": chordText.settingsJSON]))
        check("a non-object record is reported", invalid.count == 1)
        check("the existing shortcut survives", fixture.hotKeys.binding(for: action) == chord)
        check("the existing alias survives", fixture.aliases.alias(for: key) == "ch")
        check("the item stays hidden", !fixture.visibility.isItemVisible(key: key))
        check(
            "preserving a record does not publish unchanged values",
            fixture.aliases.revision == aliasRevision && fixture.visibility.revision == visibilityRevision)

        let fields = binding.write(
            .object([
                "clipboard-history": .object(["shortcut": 5, "alias": true, "showInLauncher": "no"])
            ]))
        check("invalid fields are reported", fields.count == 3)
        check("invalid fields preserve the shortcut", fixture.hotKeys.binding(for: action) == chord)
        check("invalid fields preserve the alias", fixture.aliases.alias(for: key) == "ch")
        check("invalid fields preserve visibility", !fixture.visibility.isItemVisible(key: key))

        check(
            "a partial edit applies",
            binding.write(
                .object([
                    "clipboard-history": .object(["alias": "history"])
                ])
            ).isEmpty)
        check("the shortcut stays put", fixture.hotKeys.binding(for: action) == chord)
        check("the alias changes", fixture.aliases.alias(for: key) == "history")

        check("deleting a record applies", binding.write(.object([])).isEmpty)
        check("deletion clears its shortcut", fixture.hotKeys.binding(for: action) == nil)
        check("deletion clears its alias", fixture.aliases.alias(for: key) == nil)
        check("deletion restores visibility", fixture.visibility.isItemVisible(key: key))
    }

    private static func testAppRegistration() throws {
        let fixture = Fixture()
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "settings.toml")
        let binding = fixture.file.appsBinding(for: .applications)
        let repository = SettingsFileRepository(fileURL: url, bindings: [binding], commit: fixture.shortcuts.commit)
        let action = HotKeyAction.app(bundleID: bundleID)
        let staleAction = HotKeyAction.app(bundleID: "com.example.unlisted")
        fixture.hotKeys.setBinding(chord, for: staleAction)

        func reload(_ toml: String) throws -> Bool {
            try Data(toml.utf8).write(to: url)
            return repository.reload()
        }

        let table = "[applications.\"\(bundleID)\"]\n"
        let initial = try reload(table + """
            shortcut = "\(chordText)"
            alias = "work"
            showInLauncher = false
            """)
        check("configuring a hidden app with a shortcut succeeds", initial)
        check("only the stated app is registered", fixture.index.registeredAppIDs == [bundleID])
        check("unlisted shortcuts cannot conflict with a configured shortcut",
              fixture.hotKeys.binding(for: staleAction) == nil && fixture.hotKeys.binding(for: action) == chord)
        check("an explicit hidden app stays hidden", !fixture.visibility.isItemVisible(key: bundleID))
        AppLauncher.toggledBundleIDs.removeAll()
        HotKeyCenter.current?.entries[action.defaultsKey]?.onKeyDown(0)
        check("the registered chord launches the configured app", AppLauncher.toggledBundleIDs == [bundleID])

        let invalid = try reload(table + "showInLauncher = 5")
        check("a malformed record preserves the previous registration", !invalid)
        check("its existing shortcut survives", fixture.hotKeys.binding(for: action) == chord)

        let defaults = try reload(table)
        check("an empty table registers the app", defaults && fixture.index.registeredAppIDs == [bundleID])
        check("the empty record survives readback", binding.read()[bundleID] != nil)
        check(
            "omitting the shortcut removes the binding and registration",
            fixture.hotKeys.binding(for: action) == nil && HotKeyCenter.current?.entries[action.defaultsKey] == nil)
        check("omitting the alias clears it", fixture.aliases.alias(for: bundleID) == nil)
        check("visibility defaults to true", fixture.visibility.isItemVisible(key: bundleID))

        let omitted = try reload("[general]\nlanguage = \"es\"\n")
        check("omitting the app list clears registrations", omitted && fixture.index.registeredAppIDs.isEmpty)
    }

    private static func testMovedShortcut() {
        let fixture = Fixture()
        fixture.hotKeys.setBinding(chord, for: .command(.clipboardHistory))
        let launcher = fixture.shortcuts.binding(
            for: .launcherShortcut, action: .togglePalette, name: "App Launcher")
        let clipboard = fixture.file.commandsBinding(for: .clipboardCommands, owner: .clipboard)
        let issues =
            launcher.write(chordText.settingsJSON) + clipboard.write(.object([])) + fixture.shortcuts.commit()
        check("a shortcut moves across sections without a conflict", issues.isEmpty)
        check("the launcher receives the chord", fixture.hotKeys.binding(for: .togglePalette) == chord)
        check(
            "Clipboard History releases it", fixture.hotKeys.binding(for: .command(.clipboardHistory)) == nil)
    }

    private static func check(_ description: String, _ condition: @autoclosure () -> Bool) {
        if condition() {
            print("PASS  \(description)")
        } else {
            print("FAIL  \(description)")
            failures += 1
        }
    }

    @MainActor
    private final class Fixture {
        let index = AppIndex()
        let hotKeys: HotKeyManager
        let aliases: AliasStore
        let visibility: VisibilityStore
        let shortcuts: HotKeySettingsFile
        let file: LauncherSettingsFile
        private let suite = "launcher-settings-file-test-\(UUID().uuidString)"
        private let defaults: UserDefaults

        init() {
            defaults = UserDefaults(suiteName: suite)!
            hotKeys = HotKeyManager(defaults: defaults)
            aliases = AliasStore(defaults: defaults)
            visibility = VisibilityStore(defaults: defaults)
            hotKeys.allowsAction = { [visibility] in visibility.allowsHotKey($0) }
            shortcuts = HotKeySettingsFile(hotKeys: hotKeys)
            file = LauncherSettingsFile(
                appIndex: index, aliases: aliases, visibility: visibility, shortcuts: shortcuts)
        }

        isolated deinit { defaults.removePersistentDomain(forName: suite) }
    }
}

// In-memory scanning and Carbon keep the shipped bindings and stores safe to test.
struct AppEntry: Sendable {
    enum Kind: String, Sendable { case application, systemSettings, systemAction, command }
    let id: String
    let name: String
    let url: URL
    let bundleID: String?
    let kind: Kind
    var settingsOwner: SettingsTab?
    var subtitle: String?
    var alternateTitles: [String] = []
    var preferenceKey: String { bundleID ?? id }
}

@MainActor
@Observable
final class AppIndex {
    private(set) var registeredAppIDs: Set<String> = []

    func setRegisteredApps(_ ids: Set<String>) { registeredAppIDs = ids }
}
