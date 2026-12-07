import Foundation

/// The per-channel storage roots. Keyed by bundle id so a Dev build never shares a stable's dirs.
enum AppPaths {
    static let stableBundleID = "dev.alejgr.tinycast"

    #if LAUNCHER_BENCHMARK
    static let benchmarkDirectory = FileManager.default.temporaryDirectory
        .appending(path: "tinycast-launcher-benchmark-\(UUID().uuidString)", directoryHint: .isDirectory)
    #endif

    static func caches(
        bundleID: String = Bundle.main.bundleIdentifier ?? stableBundleID
    ) -> URL {
        root(.cachesDirectory, bundleID: bundleID)
    }

    static func applicationSupport(
        bundleID: String = Bundle.main.bundleIdentifier ?? stableBundleID
    ) -> URL {
        root(.applicationSupportDirectory, bundleID: bundleID)
    }

    static func applicationSupportLocation(
        bundleID: String = Bundle.main.bundleIdentifier ?? stableBundleID
    ) -> URL {
        location(.applicationSupportDirectory, bundleID: bundleID)
    }

    /// Settings are scoped to each bundle identifier.
    static func settingsFile(
        bundleID: String = Bundle.main.bundleIdentifier ?? stableBundleID
    ) -> URL {
        #if LAUNCHER_BENCHMARK
        benchmarkDirectory.appending(path: "settings.toml", directoryHint: .notDirectory)
        #else
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: ".config", directoryHint: .isDirectory)
            .appending(path: configFolderName(bundleID: bundleID), directoryHint: .isDirectory)
            .appending(path: "settings.toml", directoryHint: .notDirectory)
        #endif
    }

    private static func configFolderName(bundleID: String) -> String {
        if bundleID == stableBundleID { return "tinycast" }
        guard bundleID.hasPrefix(stableBundleID + ".") else { return bundleID }
        return "tinycast-" + bundleID.dropFirst(stableBundleID.count + 1)
    }

    private static func root(
        _ directory: FileManager.SearchPathDirectory, bundleID: String
    ) -> URL {
        let url = location(directory, bundleID: bundleID)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func location(_ directory: FileManager.SearchPathDirectory, bundleID: String) -> URL {
        #if LAUNCHER_BENCHMARK
        benchmarkDirectory.appending(path: directory == .cachesDirectory ? "Caches" : "Application Support")
        #else
        FileManager.default.urls(for: directory, in: .userDomainMask)[0]
            .appendingPathComponent(bundleID, isDirectory: true)
        #endif
    }
}
