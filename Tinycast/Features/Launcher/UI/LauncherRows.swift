import Foundation

struct LauncherRows {
    struct Key: Equatable {
        let query: String
        let ordered: AppIndex.Results
        let pinned: Bool
        let calculation: CalcResult?
        let fallbacks: [FallbackEntry]
    }

    struct FallbackEntry: Equatable {
        let fallback: Fallback
        let entry: AppEntry
    }

    /// The card is a row like any other, so the flat selection indexes `rows` with no offset.
    enum Option: Equatable, Identifiable {
        case calc(CalcResult)
        case color(ColorValue)
        case entry(AppEntry)
        /// Prefixed, because the same command can also be a ranked hit above its own fallback row.
        case fallback(Fallback, AppEntry)

        var favoriteKey: String? {
            switch self {
            case .entry(let entry):
                CommandCatalog.isQueryDriven(entry) ? nil : entry.preferenceKey
            default: nil
            }
        }

        var id: String {
            switch self {
            case .calc: return "calc-card"
            case .color: return "color-card"
            case .entry(let app): return app.id
            case .fallback(let fallback, _): return "fallback-" + fallback.id
            }
        }
    }

    enum Card: Equatable {
        case calc(CalcResult)
        case color(ColorValue)

        var sectionTitle: String {
            switch self {
            case .calc: String(localized: "Calculator")
            case .color: String(localized: "Color")
            }
        }

        var row: Option {
            switch self {
            case .calc(let result): .calc(result)
            case .color(let color): .color(color)
            }
        }
    }

    enum DisplayRow: Identifiable {
        case header(String)
        case card(Card)
        case app(AppEntry)
        case favorite(AppEntry, index: Int)
        case fallback(FallbackEntry, index: Int)

        var id: String {
            switch self {
            case .header(let title): "header-" + title
            case .card(let card): card.row.id
            case .app(let app), .favorite(let app, _): app.id
            case .fallback(let item, _): "fallback-" + item.fallback.id
            }
        }

        var selection: Option? {
            switch self {
            case .header: nil
            case .card(let card): card.row
            case .app(let app), .favorite(let app, _): .entry(app)
            case .fallback(let item, _): .fallback(item.fallback, item.entry)
            }
        }
    }

    let selectable: [Option]
    let display: [DisplayRow]
    let favorites: [AppEntry]
    let card: Card?
    let fallbackCount: Int
    let hasEmptyQuery: Bool

    init(_ key: Key) {
        let hasEmptyQuery = key.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let ordered = key.ordered
        let favorites = Array(ordered.entries.prefix(ordered.favoriteCount))
        let results = ordered.entries.dropFirst(ordered.favoriteCount)
        let suggestionCount = hasEmptyQuery ? ordered.suggestionCount : 0
        let suggestions = results.prefix(suggestionCount)
        let matches = results.dropFirst(suggestionCount).prefix(ordered.matchCount)
        let rest = results.dropFirst(suggestionCount + ordered.matchCount)
        let card = Self.card(query: key.query, pinned: key.pinned, calculation: key.calculation)

        var display: [DisplayRow] = []
        if let card { display += [.header(card.sectionTitle), .card(card)] }
        if !favorites.isEmpty {
            display.append(.header(String(localized: "Favorites")))
            display += favorites.enumerated().map { .favorite($1, index: $0) }
        }
        if !suggestions.isEmpty {
            display.append(.header(String(localized: "Suggestions")))
            display += suggestions.map(DisplayRow.app)
        }
        if !matches.isEmpty {
            display.append(.header(String(localized: "Results")))
            display += matches.map(DisplayRow.app)
        }

        let groups = Dictionary(grouping: rest, by: \.kind)
        let kinds: [AppEntry.Kind] = [
            .application, .systemSettings, .quicklink, .systemAction, .windowLayout, .windowRoom,
            .windowCommand, .customCommand, .command
        ]
        for kind in kinds {
            guard let entries = groups[kind] else { continue }
            display.append(.header(kind.descriptor.sectionTitle.resolved()))
            display += entries.map(DisplayRow.app)
        }
        assert(groups.keys.allSatisfy(kinds.contains), "Launcher category is missing from the section order")

        if !key.fallbacks.isEmpty {
            display.append(.header(Fallback.sectionTitle(query: key.query)))
            display += key.fallbacks.enumerated().map { .fallback($1, index: $0) }
        }

        self.selectable = display.compactMap(\.selection)
        self.display = display
        self.favorites = favorites
        self.card = card
        self.fallbackCount = key.fallbacks.count
        self.hasEmptyQuery = hasEmptyQuery
    }

    private static func card(query: String, pinned: Bool, calculation: CalcResult?) -> Card? {
        if let calculation { return .calc(calculation) }
        guard !pinned else { return nil }
        return ColorValue.parse(query).map(Card.color)
    }
}
