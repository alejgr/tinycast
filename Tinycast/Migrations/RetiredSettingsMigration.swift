import Foundation

enum RetiredSettingsMigration {
    static func run(fileURL: URL, defaults: UserDefaults = .standard) {
        let compactKey = "compactBarCommands"
        if let commands = defaults.stringArray(forKey: compactKey), commands.contains("command:search-emoji") {
            defaults.set(commands.filter { $0 != "command:search-emoji" }, forKey: compactKey)
        }

        guard fileURL.pathExtension == "json",
            let data = try? Data(contentsOf: fileURL),
            let updated = cleanJSON(data)
        else { return }
        try? updated.write(to: fileURL.resolvingSymlinksInPath(), options: .atomic)
    }

    static func cleanJSON(_ data: Data) -> Data? {
        guard var settings = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }

        var changed = settings.removeValue(forKey: "emoji") != nil
        if var general = settings["general"] as? [String: Any] {
            let updates = general.removeValue(forKey: "automaticallyCheckForUpdates")
            let reminders = general.removeValue(forKey: "supportReminders")
            if updates != nil || reminders != nil {
                settings["general"] = general
                changed = true
            }
        }
        if var appearance = settings["appearance"] as? [String: Any],
            let compact = appearance["compactBarCommands"] as? [String],
            compact.contains("command:search-emoji")
        {
            appearance["compactBarCommands"] = compact.filter { $0 != "command:search-emoji" }
            settings["appearance"] = appearance
            changed = true
        }
        guard changed else { return nil }
        return try? JSONSerialization.data(withJSONObject: settings, options: [.prettyPrinted, .sortedKeys])
    }
}
