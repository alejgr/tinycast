import Foundation

@MainActor
enum AppLauncher {
    static var toggledBundleIDs: [String] = []
    static func toggle(bundleID: String) { toggledBundleIDs.append(bundleID) }
    static func openSettingsPane(bundleID: String) {}
}
@MainActor
final class ModifierTapMonitor {
    var isPaused = false
    var onTrigger: ((HotKeyBinding) -> Void)?
    func start() {}
    func update(bound: Set<HotKeyBinding>) {}
}
@MainActor
final class ShortcutCaptureSession {
    func start(action: HotKeyAction, hotKeys: HotKeyManager) {}
    func stop() {}
}
@MainActor
final class HotKeyCenter {
    struct Entry {
        let shortcut: KeyShortcut
        let onKeyDown: (UInt64) -> Void
        let onKeyUp: (() -> Void)?
    }
    static weak var current: HotKeyCenter?
    var entries: [String: Entry] = [:]
    var isPaused = false
    init() { Self.current = self }
    func register(
        id: String, shortcut: KeyShortcut, onKeyDown: @escaping (UInt64) -> Void, onKeyUp: (() -> Void)? = nil
    ) {
        entries[id] = Entry(shortcut: shortcut, onKeyDown: onKeyDown, onKeyUp: onKeyUp)
    }
    func unregister(id: String) { entries[id] = nil }
}
