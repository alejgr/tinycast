import Foundation

enum CommandID: String, CaseIterable, Sendable {
    case sample
    var name: String { rawValue }
    var hotKeyAction: HotKeyAction? { .command(self) }
}
struct SystemAction {
    enum ID: String, CaseIterable, Sendable { case sample }
    let name: String
}
enum SystemActionCatalog {
    static func action(id: SystemAction.ID) -> SystemAction { SystemAction(name: id.rawValue) }
}
struct WindowCommand {
    enum ID: String, CaseIterable, Sendable { case sample }
    let name: String
}
enum WindowCommandCatalog {
    static func command(id: WindowCommand.ID) -> WindowCommand? { WindowCommand(name: id.rawValue) }
}
