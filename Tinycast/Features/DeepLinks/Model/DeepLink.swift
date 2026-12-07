import Foundation

/// A built-in `tinycast://` link. See deeplinks.md.
enum DeepLink: Equatable, Sendable {
    case launcher(fallbackText: String?)
    /// `<kind>/<id>` for the launcher row `<kind>:<id>`, run as its shortcut would be.
    case entry(HotKeyAction, DeepLinkInput)
    case windowSize(CustomWindowSize)

    static let searchHost = "search"
    static let windowSizeHost = "window-size"

    init?(url: URL, scheme: String) {
        guard url.scheme?.lowercased() == scheme else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let input = DeepLinkInput(queryItems: items),
            let link = Self.link(
                host: url.host(percentEncoded: false)?.lowercased() ?? "",
                path: String(url.path(percentEncoded: false).dropFirst()), input: input)
        else { return nil }
        self = link
    }

    /// Nil for a row no link can run, so a copied link always resolves.
    static func url(forEntryID entryID: String, scheme: String, input: DeepLinkInput = .none) -> URL? {
        guard HotKeyAction(entryID: entryID) != nil,
            let colon = entryID.firstIndex(of: ":")
        else { return nil }
        return url(
            scheme: scheme, host: String(entryID[..<colon]),
            path: String(entryID[entryID.index(after: colon)...]), input: input)
    }

    private static func url(scheme: String, host: String, path: String, input: DeepLinkInput) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.path = "/" + path
        let items = input.percentEncodedQueryItems
        if !items.isEmpty { components.percentEncodedQueryItems = items }
        return components.url
    }

    private static func link(host: String, path: String, input: DeepLinkInput) -> DeepLink? {
        switch (host, path.isEmpty) {
        case ("", true), (searchHost, true):
            return .launcher(fallbackText: input.fallbackText)
        case (windowSizeHost, true):
            guard case .named(let fields)? = input.arguments else { return nil }
            return CustomWindowSize(linkFields: fields).map { .windowSize($0) }
        case (_, true):
            return nil
        default:
            return HotKeyAction(entryID: host + ":" + path).map { .entry($0, input) }
        }
    }
}
