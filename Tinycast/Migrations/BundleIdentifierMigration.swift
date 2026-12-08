import AppKit
import Foundation
import SQLite3
import os

enum BundleIdentifierMigration {
    /// The named preference domains; a harness passes its own, since macOS never forgets a real one.
    struct Preferences {
        var read: (String) -> [String: Any]?
        var write: ([String: Any], String) -> Void

        static var standard: Preferences {
            Preferences(
                read: UserDefaults.standard.persistentDomain(forName:),
                write: UserDefaults.standard.setPersistentDomain(_:forName:))
        }
    }

    /// A path through an old folder however it is spelled: absolute, `~/`, `$HOME`, escaped or a URL.
    private struct PathRewrite {
        private let legacy: String
        private let expression: NSRegularExpression?
        private let template: String

        init(legacy: String, current: String) {
            self.legacy = legacy
            expression = try? NSRegularExpression(
                pattern: "(?<=/|%2[Ff])" + NSRegularExpression.escapedPattern(for: legacy)
                    + #"(?![A-Za-z0-9._-])"#)
            template = NSRegularExpression.escapedTemplate(for: current)
        }

        func rewriting(_ text: String) -> String {
            guard let expression, text.contains(legacy) else { return text }
            return expression.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }

        /// Strings, dictionary keys, and JSON-encoded data such as a custom command's settings.
        func rewriting(value: Any) -> Any {
            switch value {
            case let text as String:
                rewriting(text)
            case let data as Data:
                rewriting(json: data)
            case let list as [Any]:
                list.map { rewriting(value: $0) }
            case let table as [String: Any]:
                Dictionary(
                    table.map { (rewriting($0.key), rewriting(value: $0.value)) },
                    uniquingKeysWith: { _, last in last })
            default:
                value
            }
        }

        /// JSON only: a binary property list would break when a path inside it changes length.
        private func rewriting(json data: Data) -> Data {
            guard let text = String(bytes: data, encoding: .utf8), text.contains(legacy),
                (try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed)) != nil
            else { return data }
            return Data(rewriting(text).utf8)
        }
    }

    private static let importedKey = "BundleIdentifierMigration.importedPreviousBundle"
    private static let logger = Logger(subsystem: "com.tinycast", category: "Migration")

    @MainActor
    static func run() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        do {
            for legacy in legacyIdentifiers(for: bundleID) {
                guard NSRunningApplication.runningApplications(withBundleIdentifier: legacy).isEmpty else { return }
                if try copySavedState(from: legacy, to: bundleID, library: library, preferences: .standard) { return }
            }
        } catch {
            logger.error("Copying data from the previous bundle failed: \(error.localizedDescription)")
        }
    }

    static func legacyIdentifiers(for bundleID: String) -> [String] {
        switch bundleID {
        case "dev.alejgr.tinycast": ["com.alejgr.tinycast"]
        case "dev.alejgr.tinycast.dev": ["com.alejgr.tinycast.dev", "com.abueammar.tinycast.dev"]
        default: []
        }
    }

    @discardableResult
    static func copySavedState(
        from legacy: String, to current: String, library: URL, preferences: Preferences
    ) throws -> Bool {
        let currentPreferences = preferences.read(current) ?? [:]
        guard currentPreferences[importedKey] as? Bool != true else { return true }
        let support = library.appending(path: "Application Support", directoryHint: .isDirectory)
        let source = support.appending(path: legacy, directoryHint: .isDirectory)
        let destination = support.appending(path: current, directoryHint: .isDirectory)
        var previousPreferences = preferences.read(legacy) ?? [:]
        let hasSavedFiles = FileManager.default.fileExists(atPath: source.path)
        guard hasSavedFiles || !previousPreferences.isEmpty else { return false }

        if hasSavedFiles { try copySavedFiles(from: source, to: destination) }
        previousPreferences.removeValue(forKey: "BundleIdentifierHandoff.launchAtLogin")
        let rewrite = PathRewrite(legacy: legacy, current: current)
        let updated = previousPreferences.mapValues { rewrite.rewriting(value: $0) }
        var merged = updated.merging(currentPreferences) { _, current in current }
        merged[importedKey] = true
        preferences.write(merged, current)
        return true
    }

    private static func copySavedFiles(from source: URL, to destination: URL) throws {
        let files = FileManager.default
        try files.createDirectory(at: destination, withIntermediateDirectories: true)
        for name in ["launcher-ranking.json", "calculator-history.json", "room-parking.json"] {
            try copyIfMissing(source.appending(path: name), to: destination.appending(path: name))
        }

        let images = source.appending(path: "images", directoryHint: .isDirectory)
        let imageDestination = destination.appending(path: "images", directoryHint: .isDirectory)
        if files.fileExists(atPath: images.path) {
            try files.createDirectory(at: imageDestination, withIntermediateDirectories: true)
            for name in try files.contentsOfDirectory(atPath: images.path) {
                try copyIfMissing(images.appending(path: name), to: imageDestination.appending(path: name))
            }
        }

        let clipboard = source.appending(path: "clipboard.sqlite3")
        let output = destination.appending(path: clipboard.lastPathComponent)
        guard files.fileExists(atPath: clipboard.path), !files.fileExists(atPath: output.path) else { return }
        let staging = destination.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: staging) }
        let snapshot = staging.appending(path: clipboard.lastPathComponent)
        try copyDatabase(clipboard, to: snapshot)
        try repointClipboard(snapshot, from: source.path + "/", to: destination.path + "/")
        try files.moveItem(at: snapshot, to: output)
    }

    private static func copyIfMissing(_ source: URL, to destination: URL) throws {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path), !files.fileExists(atPath: destination.path) else { return }
        try files.copyItem(at: source, to: destination)
    }

    private static func copyDatabase(_ database: URL, to snapshot: URL) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
            execute(db, "VACUUM INTO ?1", snapshot.path)
        else { throw CocoaError(.fileReadUnknown) }
    }

    private static func repointClipboard(_ database: URL, from source: String, to destination: String) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
            execute(db, "UPDATE items SET image_path = replace(image_path, ?1, ?2)", source, destination),
            execute(db, "UPDATE items SET text = replace(text, ?1, ?2) WHERE kind = 'file'", source, destination)
        else { throw CocoaError(.fileWriteUnknown) }
    }

    private static func execute(_ db: OpaquePointer?, _ sql: String, _ values: String...) -> Bool {
        guard let statement = prepare(db, sql, values) else { return false }
        defer { sqlite3_finalize(statement) }
        return sqlite3_step(statement) == SQLITE_DONE
    }

    private static func prepare(_ db: OpaquePointer?, _ sql: String, _ values: [String]) -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            sqlite3_finalize(statement)
            return nil
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
        }
        return statement
    }
}
