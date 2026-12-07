import Foundation
import SQLite3

@main
@MainActor
struct BundleIdentifierMigrationTests {
    static var failures = 0
    static var passes = 0

    static func check(_ name: String, _ condition: Bool) {
        if condition {
            passes += 1
        } else {
            failures += 1
            print("FAIL: \(name)")
        }
    }

    static func main() throws {
        mapsIdentifiers()
        try copiesDevelopmentDataOnce()

        print("\(passes) passed, \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func mapsIdentifiers() {
        check(
            "Release imports from the previous Release identifier",
            BundleIdentifierMigration.legacyIdentifiers(for: "dev.alejgr.tinycast") == ["com.alejgr.tinycast"])
        check(
            "Debug prefers the previous fork identifier before the upstream Debug identifier",
            BundleIdentifierMigration.legacyIdentifiers(for: "dev.alejgr.tinycast.dev")
                == ["com.alejgr.tinycast.dev", "com.abueammar.tinycast.dev"])
        for identifier in ["dev.alejgr.tinycast.launcher-benchmark", "com.alejgr.tinycast", "com.abueammar.tinycast.dev"] {
            check("leaves \(identifier) alone", BundleIdentifierMigration.legacyIdentifiers(for: identifier).isEmpty)
        }
    }

    static func copiesDevelopmentDataOnce() throws {
        let fixture = try Fixture()
        defer { fixture.remove() }
        let source = fixture.legacyHome
        let image = source.appending(path: "images/item.png")
        let database = source.appending(path: "clipboard.sqlite3")
        try fixture.write("image data", to: image)
        try fixture.write("unrelated", to: source.appending(path: "extension-data/unused.txt"))
        try fixture.write("old ranking", to: source.appending(path: "launcher-ranking.json"))
        try fixture.write("new ranking", to: fixture.home.appending(path: "launcher-ranking.json"))
        try fixture.makeClipboard(imagePaths: [image.path])
        fixture.domains.values[fixture.legacy] = ["example": "old"]
        fixture.domains.values[fixture.current] = ["preserved": true]

        try fixture.migrate()
        let newImage = fixture.home.appending(path: "images/item.png")
        let newDatabase = fixture.home.appending(path: "clipboard.sqlite3")
        check("clipboard files are copied", FileManager.default.fileExists(atPath: newImage.path))
        check("unrelated files are skipped",
              !FileManager.default.fileExists(atPath: fixture.home.appending(path: "extension-data").path))
        let ranking = try String(contentsOf: fixture.home.appending(path: "launcher-ranking.json"), encoding: .utf8)
        check("new data is kept", ranking == "new ranking")
        check("Dev inherits missing preferences", fixture.domains.values[fixture.current]?["example"] as? String == "old")
        check("old preferences stay readable", fixture.domains.values[fixture.legacy]?["example"] as? String == "old")
        check("the imported database points to the copied image",
              fixture.imagePaths(in: newDatabase).contains(newImage.path))
        check("the original database still points to the original image",
              fixture.imagePaths(in: database).contains(image.path))
        fixture.domains.values[fixture.current]?.removeValue(forKey: "example")
        try fixture.migrate()
        check("later launches do not reset preferences", fixture.domains.values[fixture.current]?["example"] == nil)
    }
}

final class Domains {
    var values: [String: [String: Any]] = [:]

    var preferences: BundleIdentifierMigration.Preferences {
        BundleIdentifierMigration.Preferences(
            read: { self.values[$0] }, write: { self.values[$1] = $0 })
    }
}

/// A scratch Library, removed afterwards.
struct Fixture {
    let root: URL
    let support: URL
    let current = "dev.alejgr.tinycast.dev"
    let legacy = "com.alejgr.tinycast.dev"
    let domains = Domains()

    var home: URL { support.appending(path: current, directoryHint: .isDirectory) }
    var legacyHome: URL { support.appending(path: legacy, directoryHint: .isDirectory) }

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(
            path: "tinycast-migration-\(UUID().uuidString)", directoryHint: .isDirectory)
        support = root.appending(path: "Application Support", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    }

    func migrate() throws {
        try BundleIdentifierMigration.copySavedState(
            from: legacy, to: current, library: root, preferences: domains.preferences)
    }

    func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func makeClipboard(imagePaths: [String?]) throws {
        let rows = imagePaths.map { path in
            "INSERT INTO items VALUES('\(UUID())', 'image', NULL, \(path.map { "'\($0)'" } ?? "NULL"));"
        }
        try sqlite(
            legacyHome.appending(path: "clipboard.sqlite3"),
            "PRAGMA journal_mode=WAL; CREATE TABLE items(id TEXT, kind TEXT, text TEXT, image_path TEXT);"
                + rows.joined())
    }

    func sqlite(_ database: URL, _ sql: String) throws {
        try FileManager.default.createDirectory(
            at: database.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open(database.path, &db) == SQLITE_OK,
            sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
        else { throw CocoaError(.fileWriteUnknown) }
    }

    func imagePaths(in database: URL) -> [String?] {
        column(in: database, "SELECT image_path FROM items")
    }

    func column(in database: URL, _ select: String) -> [String?] {
        var db: OpaquePointer?
        var statement: OpaquePointer?
        defer {
            sqlite3_finalize(statement)
            sqlite3_close(db)
        }
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
            sqlite3_prepare_v2(db, select, -1, &statement, nil) == SQLITE_OK
        else { return [] }
        var values: [String?] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            values.append(sqlite3_column_text(statement, 0).map { String(cString: $0) })
        }
        return values
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
