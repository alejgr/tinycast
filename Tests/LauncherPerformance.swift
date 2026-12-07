#if LAUNCHER_BENCHMARK
import AppKit
import Carbon.HIToolbox
import Darwin

@main
@MainActor
enum LauncherPerformance {
    private static let bundleID = "dev.alejgr.tinycast.launcher-benchmark"
    private static let appCount = 40
    private static let expansionCycles = 12
    private static let navigationSweeps = 3

    static func main() {
        let app = NSApplication.shared
        if Bundle.main.bundleIdentifier == bundleID { app.setActivationPolicy(.accessory) }
        Task { @MainActor in
            do {
                try require(Bundle.main.bundleIdentifier == bundleID, "benchmark bundle identity")
                try require(NSScreen.main != nil, "a logged-in macOS desktop")
                let report = try await run()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                FileHandle.standardOutput.write(try encoder.encode(report) + Data("\n".utf8))
                if let path = CommandLine.arguments.dropFirst().first {
                    try compare(report, baseline: URL(fileURLWithPath: path))
                }
                exit(0)
            } catch {
                FileHandle.standardError.write(Data("Launcher benchmark: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        app.run()
    }

    private static func run() async throws -> Report {
        let directory = AppPaths.benchmarkDirectory
        let previousApp = NSWorkspace.shared.frontmostApplication
        defer {
            try? FileManager.default.removeItem(at: directory)
            previousApp?.activate()
        }
        UserDefaults.standard.register(defaults: [
            AppSettingsKey.clipboardEnabled.rawValue: false,
            AppSettingsKey.compactMode.rawValue: true,
            AppSettingsKey.animationsEnabled.rawValue: true,
            AppSettingsKey.openOnCursorScreen.rawValue: false,
            AppSettingsKey.launcherShowsSuggestions.rawValue: false,
            AppSettingsKey.compactBarCommands.rawValue: [String]()
        ])

        let urls = try fixtureApps(in: directory)
        let core = AppCore.forLauncherBenchmark(fixtureURLs: urls)
        let coordinator = core.paletteCoordinator
        core.appIndex.setRegisteredApps(Set(urls.keys))
        core.appIndex.start(settings: core.settings)
        await core.appIndex.refresh()
        try require(core.appIndex.apps.filter { $0.kind == .application }.count == appCount, "all fixture apps indexed")

        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.activate()
        coordinator.showPalette(mode: .launcher)
        defer { coordinator.hidePalette(restoreFocus: false) }
        try await waitFor { coordinator.isVisible && NSApp.keyWindow is PalettePanel }
        guard let panel = NSApp.keyWindow as? PalettePanel else { throw Failure("launcher did not get focus") }
        try await Task.sleep(for: .milliseconds(350))
        try require(coordinator.paletteIsCollapsed, "launcher starts compact")
        let compactHeight = panel.frame.height

        for _ in 0..<3 { try await expandAndCollapse(panel, core: core, compactHeight: compactHeight) }
        let expand = try await measure("expand-collapse", actions: 2 * expansionCycles) {
            for _ in 0..<expansionCycles { try await expandAndCollapse(panel, core: core, compactHeight: compactHeight) }
        }

        try send(kVK_DownArrow, "\u{F701}", to: panel)
        try await waitFor { !coordinator.paletteIsCollapsed && panel.frame.height > compactHeight }
        try await Task.sleep(for: .milliseconds(350))
        let rows = core.launcherCoordinator.rows(query: "", pinnedEntryID: nil).selectable.count
        try require(rows >= appCount, "expanded launcher contains all app rows")
        let builds = core.launcherCoordinator.benchmarkRowBuilds
        let idle = try await measure("idle", actions: 0) {
            try await Task.sleep(for: .seconds(1))
        }
        try require(core.palette.selection == 0, "selection starts at the first row")

        let boundaryRepeats = 12
        let keyPresses = rows - 1 + boundaryRepeats
        let navigation = try await measure("navigate", actions: (keyPresses * 2 + 1) * navigationSweeps) {
            for _ in 0..<navigationSweeps {
                try await sweep(kVK_DownArrow, "\u{F701}", to: panel, count: keyPresses)
                try require(core.palette.selection == rows - 1, "Down reaches the final row")
                let bottomScroll = core.palette.scrollIntent
                try send(kVK_DownArrow, "\u{F701}", to: panel, repeated: true)
                try require(core.palette.scrollIntent == bottomScroll, "a repeat at the boundary keeps the scroll position")
                try await sweep(kVK_UpArrow, "\u{F700}", to: panel, count: keyPresses)
                try require(core.palette.selection == 0, "Up returns to the first row")
            }
        }
        try require(core.launcherCoordinator.benchmarkRowBuilds == builds, "navigation reuses the warmed row cache")

        try send(kVK_ANSI_4, "4", to: panel)
        try await waitFor { core.palette.query == "4" && core.launcherCoordinator.benchmarkRowBuilds > builds }
        let filtered = core.launcherCoordinator.rows(query: core.palette.query, pinnedEntryID: nil).selectable.count
        try require(filtered < rows, "typing filters rows and refreshes the cache")

        return Report(apps: appCount, rows: rows, samples: [idle, expand, navigation])
    }

    private static func expandAndCollapse(_ panel: PalettePanel, core: AppCore, compactHeight: CGFloat) async throws {
        let coordinator = core.paletteCoordinator
        try send(kVK_DownArrow, "\u{F701}", to: panel)
        try await waitFor { !coordinator.paletteIsCollapsed && panel.frame.height > compactHeight }
        try await Task.sleep(for: .milliseconds(250))
        try send(kVK_Escape, "\u{1B}", to: panel)
        try await waitFor { coordinator.paletteIsCollapsed && panel.frame.height <= compactHeight + 1 }
        try await Task.sleep(for: .milliseconds(250))
    }

    private static func sweep(_ code: Int, _ characters: String, to panel: PalettePanel, count: Int) async throws {
        for index in 0..<count {
            try send(code, characters, to: panel, repeated: index != 0)
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private static func send(_ code: Int, _ characters: String, to panel: PalettePanel, repeated: Bool = false) throws {
        try require(panel.isKeyWindow, "benchmark window lost focus before key \(code)")
        guard let event = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                context: nil, characters: characters, charactersIgnoringModifiers: characters,
                isARepeat: repeated, keyCode: UInt16(code))
        else { throw Failure("could not create key event \(code)") }
        panel.sendEvent(event)
    }

    private static func waitFor(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {
            if ContinuousClock.now >= deadline { throw Failure("timed out waiting for the launcher UI") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func fixtureApps(in directory: URL) throws -> [String: URL] {
        var urls: [String: URL] = [:]
        for index in 1...appCount {
            let suffix = String(format: "%02d", index)
            let id = bundleID + ".fixture" + suffix
            let url = directory.appending(path: "Fixture App " + suffix + ".app", directoryHint: .isDirectory)
            let contents = url.appending(path: "Contents", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
            let info = ["CFBundleIdentifier": id, "CFBundlePackageType": "APPL", "CFBundleVersion": "1"]
            try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
                .write(to: contents.appending(path: "Info.plist"))
            urls[id] = url
        }
        return urls
    }

    private struct Report: Codable {
        let apps: Int
        let rows: Int
        let samples: [Sample]
    }

    private struct Sample: Codable {
        let scenario: String
        let actions: Int
        let wallMilliseconds: Double
        let cpuMilliseconds: Double

        let cpuPercent: Double
        let cpuMillisecondsPerAction: Double?
    }

    private static func measure(
        _ scenario: String, actions: Int, work: () async throws -> Void
    ) async throws -> Sample {
        let start = ContinuousClock.now
        let cpu = try processCPU()
        try await work()
        let duration = start.duration(to: .now).components
        let wallMilliseconds = Double(duration.seconds) * 1_000 + Double(duration.attoseconds) / 1e15
        let cpuMilliseconds = try processCPU() - cpu
        return Sample(
            scenario: scenario, actions: actions, wallMilliseconds: wallMilliseconds,
            cpuMilliseconds: cpuMilliseconds, cpuPercent: 100 * cpuMilliseconds / wallMilliseconds,
            cpuMillisecondsPerAction: actions > 0 ? cpuMilliseconds / Double(actions) : nil)
    }

    private static func processCPU() throws -> Double {
        var usage = rusage()
        try require(getrusage(RUSAGE_SELF, &usage) == 0, "process CPU time is available")
        let seconds = usage.ru_utime.tv_sec + usage.ru_stime.tv_sec
        let microseconds = usage.ru_utime.tv_usec + usage.ru_stime.tv_usec
        return Double(seconds) * 1_000 + Double(microseconds) / 1_000
    }

    private static func compare(_ latest: Report, baseline: URL) throws {
        let previous = try JSONDecoder().decode(Report.self, from: Data(contentsOf: baseline))
        try require(latest.apps == previous.apps && latest.rows == previous.rows, "baseline fixture matches")
        for sample in latest.samples where sample.actions > 0 {
            guard let reference = previous.samples.first(where: { $0.scenario == sample.scenario }),
                reference.actions == sample.actions,
                let old = reference.cpuMillisecondsPerAction, let new = sample.cpuMillisecondsPerAction
            else { throw Failure("baseline scenario differs for \(sample.scenario)") }
            let tolerance = max(old * 0.20, 0.5)
            if new - old > tolerance {
                throw Failure(String(format: "%@ uses %.2f ms of CPU per action, baseline %.2f ms", sample.scenario, new, old))
            }
        }
    }

    private static func require(_ condition: Bool, _ message: String) throws {
        if !condition { throw Failure(message) }
    }

    private struct Failure: LocalizedError {
        private let detail: String
        init(_ detail: String) { self.detail = detail }
        var errorDescription: String? { detail }
    }
}
#endif
