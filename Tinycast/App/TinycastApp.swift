import SwiftUI

@main
enum TinycastLaunch {
    static func main() {
        BundleIdentifierMigration.run()
        RetiredSettingsMigration.run(fileURL: AppPaths.settingsFile())
        let url = AppPaths.settingsFile()
        let configuredLanguage = (try? Data(contentsOf: url)).flatMap {
            try? SettingsFileFormat.parse($0, fileExtension: url.pathExtension).values[.language]?.string
        }
        AppSettings.pinLanguage(configuredLanguage.flatMap(AppLanguage.init(rawValue:)))
        TinycastApp.main()
    }
}

struct TinycastApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra(Bundle.main.appDisplayName, systemImage: "magnifyingglass", isInserted: .constant(false)) {
            EmptyView()
        }
    }
}
