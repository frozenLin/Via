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

    // Display P3 samples of the two measured Dia presets. Keep custom tints untouched.
    static func p3(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor {
        NSColor(displayP3Red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    struct Swatch {
        let panel, search, chat: NSColor

        init?(_ theme: SpaceTheme?) {
            if theme?.colors == ViaPalette.reference.colors {
                panel = ViaCommand.p3(43, 70, 87)
                search = ViaCommand.p3(88, 112, 129)
                chat = ViaCommand.p3(21, 98, 138)
            } else if theme?.colors == ViaPalette.swatches[0].colors {
                panel = ViaCommand.p3(45, 45, 45)
                search = ViaCommand.p3(75, 75, 75)
                chat = ViaCommand.p3(99, 103, 110)
            } else { return nil }
        }
    }

    @MainActor
    func selection(dark: Bool, swatch: Swatch?, theme: NSColor) -> NSColor {
        if let swatch { return self == .search ? swatch.search : swatch.chat }
        switch self {
        case .search: return dark ? NSColor.white.withAlphaComponent(0.21) : NSColor.black.withAlphaComponent(0.09)
        case .chat: return theme.blended(withFraction: 0.60, of: NSColor(hex: "#15628A")) ?? theme
        }
    }
}
