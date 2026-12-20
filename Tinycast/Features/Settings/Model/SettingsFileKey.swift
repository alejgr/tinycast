import Foundation

/// Every key settings.toml accepts, in the order the file lists them; the raw value is its path.
enum SettingsFileKey: String, CaseIterable, Sendable {
    // Spelled out, so renaming a case can never rename a key in someone's file.
    case launcherShortcut = "general.launcherShortcut"
    case reloadShortcut = "general.reloadShortcut"
    case popToRootTimeout = "general.popToRootSeconds"
    case escapeKeyBehavior = "general.escapeKeyBehavior"
    case autoSwitchInputSource = "general.autoSwitchInputSource"
    case language = "general.language"
    case appearance = "appearance.theme"
    case animationsEnabled = "appearance.animations"
    case interfaceSize = "appearance.interfaceSize"
    case compactMode = "appearance.compactMode"
    case compactBarCommands = "appearance.compactBarCommands"
    case openOnCursorScreen = "appearance.followCursorAcrossDisplays"
    case paletteDraggable = "appearance.dragToReposition"
    case hyperKey = "hyperKey.key"
    case hyperKeyIncludesShift = "hyperKey.includesShift"
    case hyperKeyQuickPress = "hyperKey.quickPress"
    case hyperKeySecureInputCompatibility = "hyperKey.secureInputCompatibility"
    case calcNumberStyle = "calculator.numberStyle"
    case launcherShowsSuggestions = "search.showsSuggestions"
    case rootSearchSensitivity = "search.sensitivity"
    case applications = "applications"
    case quicklinksEnabled = "quicklinks.enabled"
    case quicklinksShowInLauncher = "quicklinks.showInLauncher"
    case quicklinkOpensNewWindow = "quicklinks.opensNewWindow"
    case quicklinkPassesSelectedText = "quicklinks.passesSelectedText"
    case quicklinkCommands = "quicklinks.commands"
    case quicklinkItems = "quicklinks.items"
    case customCommandsEnabled = "customCommands.enabled"
    case customCommandsShowInLauncher = "customCommands.showInLauncher"
    case customCommandItems = "customCommands.items"
    case navigationEnabled = "navigation.enabled"
    case navigationCommands = "navigation.commands"
    case windowManagementEnabled = "windowManagement.enabled"
    case windowManagementShowInLauncher = "windowManagement.showInLauncher"
    case windowGap = "windowManagement.gap"
    case windowCycle = "windowManagement.cycle"
    case windowWrapsDisplays = "windowManagement.wrapDisplays"
    case windowKeepsProportions = "windowManagement.keepProportions"
    case windowLayoutsShowInLauncher = "windowManagement.layoutsShowInLauncher"
    case windowRoomsShowInLauncher = "windowManagement.roomsShowInLauncher"
    case windowShortcuts = "windowManagement.shortcuts"
    case windowAliases = "windowManagement.aliases"
    case customWindowSizes = "windowManagement.customSizes"
    case windowLayouts = "windowManagement.layouts"
    case windowRooms = "windowManagement.rooms"
    case windowManagementCommands = "windowManagement.commands"
    case clipboardEnabled = "clipboard.enabled"
    case clipboardRetention = "clipboard.retentionDays"
    case clipboardDefaultAction = "clipboard.defaultAction"
    case clipboardDisabledApps = "clipboard.disabledApps"
    case clipboardCommands = "clipboard.commands"

    var section: String { String(rawValue.prefix { $0 != "." }) }

    var name: String { String(rawValue.drop { $0 != "." }.dropFirst()) }

    /// Every section, in file order.
    static let sections: [String] = allCases.reduce(into: []) { sections, key in
        if sections.last != key.section { sections.append(key.section) }
    }
}
