import Foundation

/// Where each settings.toml key lives; exhaustive, so a new key fails to build until it is bound.
@MainActor
enum SettingsFileSchema {
    static func bindings(
        settings: AppSettings,
        shortcuts: HotKeySettingsFile, launcher: LauncherSettingsFile,
        quicklinks: QuicklinkSettingsFile,
        customCommands: CustomCommandSettingsFile,
        windowManagement: WindowManagementSettingsFile
    ) -> [SettingsFileBinding] {
        SettingsFileKey.allCases.map { key in
            binding(
                for: key, settings: settings,
                shortcuts: shortcuts, launcher: launcher, quicklinks: quicklinks,
                customCommands: customCommands, windowManagement: windowManagement)
        }
    }

    private static func binding(
        for key: SettingsFileKey, settings: AppSettings,
        shortcuts: HotKeySettingsFile,
        launcher: LauncherSettingsFile, quicklinks: QuicklinkSettingsFile,
        customCommands: CustomCommandSettingsFile,
        windowManagement: WindowManagementSettingsFile
    ) -> SettingsFileBinding {
        func bind<Root: AnyObject, Value: SettingsFileValue>(
            _ root: Root, _ path: ReferenceWritableKeyPath<Root, Value>,
            accept: @escaping (Value) -> Value? = { $0 }
        ) -> SettingsFileBinding {
            SettingsFileBinding(key, root, path, accept: accept)
        }

        switch key {
        case .launcherShortcut:
            return shortcuts.binding(
                for: key, action: .togglePalette, name: String(localized: "App Launcher"))
        case .reloadShortcut:
            return shortcuts.binding(
                for: key, action: .command(.reloadConfiguration), name: CommandID.reloadConfiguration.name)
        case .popToRootTimeout: return bind(settings, \.popToRootTimeout)
        case .escapeKeyBehavior: return bind(settings, \.escapeKeyBehavior)
        case .autoSwitchInputSource: return bind(settings, \.autoSwitchInputSourceID)
        case .language: return bind(settings, \.language)
        case .appearance: return bind(settings, \.appearance)
        case .animationsEnabled: return bind(settings, \.animationsEnabled)
        case .interfaceSize: return bind(settings, \.interfaceSize)
        case .compactMode: return bind(settings, \.compactMode)
        case .compactBarCommands:
            return bind(settings, \.compactBarCommands) {
                CommandID.validCompactBarCommands($0) ? $0 : nil
            }
        case .openOnCursorScreen: return bind(settings, \.openOnCursorScreen)
        case .paletteDraggable: return bind(settings, \.paletteDraggable)
        case .hyperKey: return bind(settings, \.hyperKey)
        case .hyperKeyIncludesShift: return bind(settings, \.hyperKeyIncludesShift)
        case .hyperKeyQuickPress: return bind(settings, \.hyperKeyQuickPress)
        case .hyperKeySecureInputCompatibility:
            return bind(settings, \.hyperKeySecureInputCompatibility)
        case .calcNumberStyle: return bind(settings, \.calcNumberStyle)
        case .launcherShowsSuggestions: return bind(settings, \.launcherShowsSuggestions)
        case .rootSearchSensitivity: return bind(settings, \.rootSearchSensitivity)
        case .applications: return launcher.appsBinding(for: key)
        case .quicklinksEnabled: return bind(settings, \.quicklinksEnabled)
        case .quicklinksShowInLauncher: return bind(settings, \.quicklinksShowInLauncher)
        case .quicklinkOpensNewWindow: return bind(settings, \.quicklinkOpensNewWindow)
        case .quicklinkPassesSelectedText: return bind(settings, \.quicklinkPassesSelectedText)
        case .quicklinkCommands: return launcher.commandsBinding(for: key, owner: .quicklinks)
        case .quicklinkItems: return quicklinks.binding
        case .customCommandsEnabled: return bind(settings, \.customCommandsEnabled)
        case .customCommandsShowInLauncher: return bind(settings, \.customCommandsShowInLauncher)
        case .customCommandItems: return customCommands.binding
        case .navigationEnabled: return bind(settings, \.navigationEnabled)
        case .navigationCommands: return launcher.commandsBinding(for: key, owner: .navigation)
        case .windowManagementEnabled: return bind(settings, \.windowManagementEnabled)
        case .windowManagementShowInLauncher:
            return bind(settings, \.windowManagementShowInLauncher)
        case .windowGap:
            return bind(settings, \.windowGap) {
                WindowPlacementEngine.gapRange.contains($0) ? $0 : nil
            }
        case .windowCycle: return bind(settings, \.windowCycle)
        case .windowWrapsDisplays: return bind(settings, \.windowWrapsDisplays)
        case .windowKeepsProportions: return bind(settings, \.windowKeepsProportions)
        case .windowLayoutsShowInLauncher: return bind(settings, \.windowLayoutsShowInLauncher)
        case .windowRoomsShowInLauncher: return bind(settings, \.windowRoomsShowInLauncher)
        case .windowShortcuts: return windowManagement.commandShortcutsBinding(for: key)
        case .windowAliases: return windowManagement.commandAliasesBinding(for: key)
        case .customWindowSizes: return windowManagement.customSizesBinding(for: key)
        case .windowLayouts: return windowManagement.layoutsBinding(for: key)
        case .windowRooms: return windowManagement.roomsBinding(for: key)
        case .windowManagementCommands:
            return launcher.commandsBinding(for: key, owner: .windowManagement)
        case .clipboardEnabled: return bind(settings, \.clipboardEnabled)
        case .clipboardRetention: return bind(settings, \.clipboardRetention)
        case .clipboardDefaultAction: return bind(settings, \.clipboardDefaultAction)
        case .clipboardDisabledApps: return bind(settings, \.clipboardDisabledApps)
        case .clipboardCommands: return launcher.commandsBinding(for: key, owner: .clipboard)
        }
    }
}

extension PopToRootTimeout: SettingsFileRawValue {}
extension EscapeKeyBehavior: SettingsFileRawValue {}
extension CommandID: SettingsFileRawValue {}
extension AppAppearance: SettingsFileRawValue {}
extension AppLanguage: SettingsFileRawValue {}
extension InterfaceSize: SettingsFileRawValue {}
extension HyperKeyPhysicalKey: SettingsFileRawValue {}
extension HyperKeyQuickPress: SettingsFileRawValue {}
extension CalcNumberStyle: SettingsFileRawValue {}
extension SearchSensitivity: SettingsFileRawValue {}
extension WindowCycle: SettingsFileRawValue {}
extension ClipboardDefaultAction: SettingsFileRawValue {}

extension ClipboardRetention: SettingsFileToken {
    var settingsToken: SettingsFileJSON {
        switch self {
        case .day: 1
        case .week: 7
        case .month: 30
        case .threeMonths: 90
        case .sixMonths: 180
        case .year: 365
        case .forever: "forever"
        }
    }
}
