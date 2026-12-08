import Foundation
import Observation

@main
@MainActor
struct SettingsFileTests {
    static var failures = 0

    static func main() async throws {
        testLayout()
        testValues()
        testFormat()
        testParseIssues()
        try testTOML()
        try testExampleTOML()
        try testRetiredEmojiSettings()
        try await testReadOnlyRepository()
        try testCommit()
        try testUnreadable()
        testPaths()

        print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
        exit(failures == 0 ? 0 : 1)
    }

    // MARK: - Layout

    private static func testLayout() {
        let malformed = SettingsFileKey.allCases.filter { key in
            key != .applications && (key.rawValue.split(separator: ".", omittingEmptySubsequences: false).count != 2
                || key.section.isEmpty || key.name.isEmpty)
        }
        check("every key is one section and one name", malformed.isEmpty)

        var closed: Set<String> = []
        var current: String?
        var reopened: [String] = []
        for key in SettingsFileKey.allCases where key.section != current {
            if let current { closed.insert(current) }
            if closed.contains(key.section) { reopened.append(key.section) }
            current = key.section
        }
        check("each section's keys are declared together", reopened.isEmpty)
        check(
            "the file only declares supported feature sections",
            SettingsFileKey.sections == [
                "general", "appearance", "hyperKey", "calculator", "search", "applications",
                "quicklinks", "navigation", "windowManagement", "clipboard"
            ])

        // A file that could switch one of these on would grant what only the app may ask for.
        let grantPaths = [
            "snippets.enabled", "extensions.enabled", "calendar.enabled",
            "calendar.autoJoinMeetings", "calendar.cameraPreview", "quickActions.enabled",
            "ai.mcpEnabled", "mcp.enabled", "clipboard.textSearchEnabled", "dictation.enabled"
        ]
        check(
            "no capability grant has a settings.json key",
            grantPaths.allSatisfy { SettingsFileKey(rawValue: $0) == nil })
    }

    // MARK: - Values

    private enum Flavor: String, CaseIterable, SettingsFileRawValue {
        case vanilla, mint
    }

    private enum Keep: Int, CaseIterable, SettingsFileToken {
        case week = 7
        case forever = -1

        var settingsToken: SettingsFileJSON {
            switch self {
            case .week: 7
            case .forever: "forever"
            }
        }
    }

    private static func testValues() {
        check("a bool reads", Bool(settingsJSON: .bool(false)) == false)
        check("a number is not a bool", Bool(settingsJSON: 1) == nil)
        check("a quoted bool is not a bool", Bool(settingsJSON: "true") == nil)
        check("a whole number reads as an Int", Int(settingsJSON: 30) == 30)
        check("a fraction is not an Int", Int(settingsJSON: .number(1.5)) == nil)
        check("a quoted number is not an Int", Int(settingsJSON: "30") == nil)
        check("a string reads", String(settingsJSON: "é/x") == "é/x")
        check(
            "a list reads whole",
            [String](settingsJSON: .array(["a", "b"])) == ["a", "b"])
        check(
            "one bad element rejects the list rather than shortening it",
            [String](settingsJSON: .array(["a", 1])) == nil)
        check("null reads as an absent optional", String?(settingsJSON: .null) == .some(nil))
        check("a value reads as a present optional", String?(settingsJSON: "x") == .some("x"))
        check("a wrong type is not an optional", String?(settingsJSON: 1) == nil)
        check("an optional writes null", (nil as String?).settingsJSON == .null)
        check("a raw enum reads its raw value", Flavor(settingsJSON: "mint") == .mint)
        check("a raw enum rejects an unknown one", Flavor(settingsJSON: "chocolate") == nil)
        check("a raw enum writes its raw value", Flavor.vanilla.settingsJSON == "vanilla")
        check("a token enum reads a number", Keep(settingsJSON: 7) == .week)
        check("a token enum reads its word", Keep(settingsJSON: "forever") == .forever)
        check("a sentinel's raw number is not its spelling", Keep(settingsJSON: -1) == nil)
        check("a token enum writes its word", Keep.forever.settingsJSON == "forever")
    }

    // MARK: - Text

    private static func testFormat() {
        let values: [SettingsFileKey: SettingsFileJSON] = [
            .windowShortcuts: .object([]),
            .autoSwitchInputSource: .null,
            .applications: .object(["com.example.app": .object([])]),
            .clipboardEnabled: true,
            .escapeKeyBehavior: "say \"hi\"\\ / é\n\t\u{01}",
            .clipboardDisabledApps: .array([]),
            .popToRootTimeout: 5,
            .windowGap: .number(-1.5)
        ]
        let golden = """
            {
              "general": {
                "popToRootSeconds": 5,
                "escapeKeyBehavior": "say \\"hi\\"\\\\ / é\\n\\t\\u0001",
                "autoSwitchInputSource": null
              },
              "applications": {
                "com.example.app": {}
              },
              "windowManagement": {
                "gap": -1.5,
                "shortcuts": {}
              },
              "clipboard": {
                "enabled": true,
                "disabledApps": []
              }
            }

            """
        let rendered = String(bytes: SettingsFileFormat.render(values), encoding: .utf8) ?? ""
        check("the file prints in key order with two-space indents", rendered == golden)
        if rendered != golden { print(rendered) }

        let parsed = try? SettingsFileFormat.parse(SettingsFileFormat.render(values))
        check("a printed file reads back to the same values", parsed?.values == values)
        check("a printed file reads back with no issues", parsed?.issues == [])
    }

    private static func testParseIssues() {
        do {
            _ = try SettingsFileFormat.parse(Data("{\n  \"general\": x\n}".utf8))
            check("invalid JSON throws", false)
        } catch {
            guard case .invalidJSON(let detail) = error else {
                return check("invalid JSON throws", false)
            }
            check("invalid JSON names the line", detail.contains("line 2"))
        }
        do {
            _ = try SettingsFileFormat.parse(Data("[1]".utf8))
            check("a file that is not an object throws", false)
        } catch {
            check("a file that is not an object throws", error == .notAnObject(nil))
        }

        let text = #"{"bogus": {}, "general": {"nope": 1}, "clipboard": {"enabled": false}, "appearance": 3}"#
        let parsed = try? SettingsFileFormat.parse(Data(text.utf8))
        check("a known key reads", parsed?.values[.clipboardEnabled] == false)
        check(
            "unknown sections and keys, and a section that is no object, are each reported",
            parsed?.issues == [
                .notAnObject("appearance"), .unknownSetting("bogus"), .unknownSetting("general.nope")
            ])
        check(
            "the HUD line names the first issue and counts the rest",
            SettingsFileIssue.summary([.unknownSetting("a.b"), .unwritable])
                == "settings.json: unknown setting “a.b” (+1 more)")
        check("no issues, no HUD", SettingsFileIssue.summary([]) == nil)
    }

    private static func testTOML() throws {
        let text = """
            # User configuration
            [general]
            language = 'es'
            launcherShortcut = "cmd+space"
            reloadShortcut = "ctrl+option+cmd+r"
            autoSwitchInputSource = { unset = true }
            [clipboard]
            disabledApps = [
              "com.example.hidden", # Comments can go inside arrays
              'com.example.other',
            ]
            [applications."com.example.app"]
            shortcut = "option+\\u0069"
            [[windowManagement.customSizes]]
            name = "Reading"
            width = "72%"
            height = 900
            """
        let parsed = try SettingsFileFormat.parse(Data(text.utf8), fileExtension: "toml")
        check("TOML uses the JSON bindings", parsed.issues.isEmpty && parsed.values[.language] == "es")
        check("TOML has an explicit clear value", parsed.values[.autoSwitchInputSource] == .null)
        check(
            "TOML reads quoted keys and Unicode escapes",
            parsed.values[.applications]?["com.example.app"]?["shortcut"] == "option+i")
        check("TOML arrays accept comments and trailing commas", parsed.values[.clipboardDisabledApps]?.items?.count == 2)
        check("TOML reads the reload shortcut", parsed.values[.reloadShortcut] == "ctrl+option+cmd+r")
        check("array tables support window sizes", parsed.values[.customWindowSizes]?.items?.first?["height"] == 900)

        do {
            let duplicate = "[general]\nlanguage = 'es'\nlanguage = 'en'\n"
            _ = try SettingsFileFormat.parse(Data(duplicate.utf8), fileExtension: "toml")
            check("duplicate TOML keys are rejected", false)
        } catch {
            check("duplicate TOML keys report the offending line", error == .invalidTOML(3))
        }
    }

    private static func testExampleTOML() throws {
        let url = URL(filePath: "settings.example.toml")
        let parsed = try SettingsFileFormat.parse(Data(contentsOf: url), fileExtension: url.pathExtension)
        check("the example configuration reads without issues", parsed.issues.isEmpty)
        check("the example configuration registers apps", parsed.values[.applications] != nil)
        check("the example configuration keeps clipboard history off", parsed.values[.clipboardEnabled] == false)
    }

    private static func testRetiredEmojiSettings() throws {
        let old = Data("""
            {"emoji":{"gridColumns":8},"general":{"automaticallyCheckForUpdates":true,"supportReminders":true},
            "appearance":{"compactBarCommands":[
            "command:search-emoji","command:clipboard-history"]},"clipboard":{"enabled":true}}
            """.utf8)
        guard let cleaned = RetiredSettingsMigration.cleanJSON(old) else {
            return check("old Emoji settings are removed", false)
        }
        let parsed = try SettingsFileFormat.parse(cleaned)
        check("old Emoji keys are removed", parsed.issues.isEmpty)
        check("remaining compact shortcuts retain their order", parsed.values[.compactBarCommands]?.items == [
            "command:clipboard-history"
        ])
        check("other preferences survive the migration", parsed.values[.clipboardEnabled] == true)
        check("the migration only changes a file once", RetiredSettingsMigration.cleanJSON(cleaned) == nil)
    }

    // MARK: - Repository

    @Observable
    final class Fixture {
        var shows = true
        var seconds = 0
        var name: String?
    }

    private static func bindings(_ fixture: Fixture) -> [SettingsFileBinding] {
        [
            SettingsFileBinding(.clipboardEnabled, fixture, \.shows),
            SettingsFileBinding(.popToRootTimeout, fixture, \.seconds) {
                (0...90).contains($0) ? $0 : nil
            },
            SettingsFileBinding(.autoSwitchInputSource, fixture, \.name)
        ]
    }

    private static func testReadOnlyRepository() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "settings.toml")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let fixture = Fixture()
        let repository = SettingsFileRepository(fileURL: url, bindings: bindings(fixture))
        repository.reload(reportMissing: false)
        check("read-only startup leaves a missing file absent", !FileManager.default.fileExists(atPath: url.path))

        let initial = "[general]\npopToRootSeconds = 15\n"
        try write(initial, to: url)
        check("manual reload can read a file created after startup", repository.reload())
        check("the new file applies", fixture.seconds == 15)

        let config = folder.appending(path: "config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        let link = config.appending(path: "settings.toml")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        let restarted = Fixture()
        let reopened = SettingsFileRepository(fileURL: link, bindings: bindings(restarted))
        reopened.reload(reportMissing: false)
        check("read-only startup loads an existing file synchronously", restarted.seconds == 15)

        let changed = "[general]\npopToRootSeconds = 30\n"
        try write(changed, to: url)
        try await Task.sleep(for: .milliseconds(500))
        check("saving does not reload Dev", restarted.seconds == 15)
        check("manual reload reads an atomic edit", reopened.reload())
        check("manual reload applies the edit", restarted.seconds == 30)

        restarted.seconds = 60
        check("manual reload reapplies unchanged bytes", reopened.reload())
        check("manual reload restores the file value", restarted.seconds == 30)
        restarted.seconds = 60
        try await Task.sleep(for: .milliseconds(500))
        check("read-only mode never writes local changes back", contents(of: url) == changed)
        try write("[general]\npopToRootSeconds =\n", to: url)
        check("manual reload rejects invalid TOML", !reopened.reload())
        check("invalid TOML preserves current settings", restarted.seconds == 60)
    }

    private static func testCommit() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "settings.json")
        try write(#"{"clipboard": {"enabled": false}}"#, to: url)

        let fixture = Fixture()
        var shownAtCommit: Bool?
        let moved = SettingsFileIssue.invalidEntry(.clipboardEnabled, "moved")
        let repository = SettingsFileRepository(fileURL: url, bindings: bindings(fixture)) {
            shownAtCommit = fixture.shows
            return [moved]
        }
        var reported: [[SettingsFileIssue]] = []
        repository.onIssues = { reported.append($0) }
        repository.reload(reportMissing: false)
        check("commit runs once every key has applied", shownAtCommit == false)
        check("and what it reports joins the file's issues", reported == [[moved]])
    }

    private static func testUnreadable() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "settings.json")
        try write("{}", to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let repository = SettingsFileRepository(fileURL: url, bindings: bindings(Fixture()))
        var reported: [[SettingsFileIssue]] = []
        repository.onIssues = { reported.append($0) }
        repository.reload(reportMissing: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        check("a file that can't be read is reported", reported == [[.unreadable]])
        check("and never replaced", contents(of: url) == "{}")
    }

    // MARK: - Paths

    private static func testPaths() {
        let expected = [
            ("dev.alejgr.tinycast", "tinycast/settings.toml"),
            ("dev.alejgr.tinycast.dev", "tinycast-dev/settings.toml"),
            ("dev.alejgr.tinycast.beta", "tinycast-beta/settings.toml"),
            ("org.example.cast", "org.example.cast/settings.toml")
        ]
        for (bundleID, path) in expected {
            check(
                "\(bundleID) keeps its settings at ~/.config/\(path)",
                AppPaths.settingsFile(bundleID: bundleID).path.hasSuffix("/.config/\(path)"))
        }
    }

    // MARK: - Helpers

    private static func scratchFolder() -> URL {
        FileManager.default.temporaryDirectory.appending(
            path: "tinycast-settings-file-test-\(UUID().uuidString)", directoryHint: .isDirectory)
    }

    private static func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)
    }

    private static func contents(of url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private static func settle(
        within timeout: Duration = .seconds(1), until condition: () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline, !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func check(_ description: String, _ condition: @autoclosure () -> Bool) {
        if condition() {
            print("PASS  \(description)")
        } else {
            print("FAIL  \(description)")
            failures += 1
        }
    }
}
