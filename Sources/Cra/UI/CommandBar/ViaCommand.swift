import AppKit

enum ViaCommand: String {
    case search = "via.search"
    case chat = "via.localChat"

    @MainActor
    static func insert(in result: inout SuggestionResult, engine: SuggestionEngine, query: String) {
        let input = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return }
        result.items.removeAll { $0.kind == .search || $0.fromSearchEngine }
        let keepFirst = result.inlineCompletion != nil || result.items.first?.startsName == true
            || result.items.first?.kind == .navigate || result.items.first?.tabID != nil
        let rows = [
            Suggestion(id: search.rawValue, kind: .search, title: input, subtitle: engine.searchEngine.name,
                       url: nil, faviconKey: nil, symbol: "magnifyingglass", trailing: "⇧⌘↩", score: 0),
            // A local command has no navigable URL, including for alternate Return actions.
            Suggestion(id: chat.rawValue, kind: .command(chat.rawValue), title: input, subtitle: "Chat",
                       url: nil, faviconKey: nil, symbol: "bubble.left", trailing: "⌃⌘↩", score: 0)
        ]
        result.items.insert(contentsOf: rows, at: keepFirst && !result.items.isEmpty ? 1 : 0)
    }

    // ScreenCaptureKit samples of the blue profile in Display P3.
    static func blueProfile(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(displayP3Red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    @MainActor
    func selection(dark: Bool, referenceBlue: Bool, theme: NSColor) -> NSColor {
        if referenceBlue { return self == .search ? Self.blueProfile(88, 112, 129) : Self.blueProfile(21, 98, 138) }
        switch self {
        case .search: return dark ? NSColor.white.withAlphaComponent(0.21) : NSColor.black.withAlphaComponent(0.09)
        case .chat: return theme.blended(withFraction: 0.60, of: NSColor(hex: "#15628A")) ?? theme
        }
    }
}
