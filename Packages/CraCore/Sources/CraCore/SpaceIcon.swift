import Foundation

/// A space's icon: an emoji, an SF Symbol from the Icon tab (Arc's 56 plus Cra's extras), a picture
/// the user chose, or none (Remove Icon). sidebar.json keeps it as `emoji`, `symbol` and
/// `iconImage`, never more than one: a symbol or picture leaves `emoji` empty.
public enum SpaceIcon: Hashable, Sendable {
    case emoji(String)
    case symbol(String)
    /// PNG bytes of a user-chosen picture, scaled small by the app.
    case image(Data)
    case none

    /// What New Space starts with.
    public static let newSpace = SpaceIcon.emoji("🌱")

    /// The stored fields: a picture wins over a symbol, and a symbol over an emoji beside it.
    public init(emoji: String, symbol: String?, image: Data? = nil) {
        if let image, !image.isEmpty { self = .image(image) }
        else if let symbol, !symbol.isEmpty { self = .symbol(symbol) } else if emoji.isEmpty { self = .none } else { self = .emoji(emoji) }
    }

    /// `Space.emoji`: empty for a symbol, a picture or no icon.
    public var emoji: String {
        if case .emoji(let e) = self { return e }
        return ""
    }

    /// `Space.symbol`.
    public var symbol: String? {
        if case .symbol(let s) = self { return s }
        return nil
    }

    /// `Space.iconImage`.
    public var image: Data? {
        if case .image(let d) = self { return d }
        return nil
    }
}

extension Space {
    /// Reading and writing both fields at once, so an emoji and a symbol never stack (#205).
    public var icon: SpaceIcon {
        get { SpaceIcon(emoji: emoji, symbol: symbol, image: iconImage) }
        set {
            if emoji != newValue.emoji { viaPrefersEmoji = nil }
            emoji = newValue.emoji
            symbol = newValue.symbol
            // Another picture (or none) starts in its own colours; the caller tints it after (SpaceIconTint).
            if iconImage != newValue.image { iconImageTinted = nil }
            iconImage = newValue.image
        }
    }

    /// The picture is drawn in the theme's ink, as a symbol is.
    public var tintsIconImage: Bool { iconImage?.isEmpty == false && iconImageTinted == true }

    /// The name as a menu lists it: the emoji first when there is one, so a space with a symbol,
    /// a picture or no icon (a dot in the dock) has no gap in front of its name.
    public var labeled: String { emoji.isEmpty ? title : "\(emoji) \(title)" }
}

/// Via's defaults come from the geometric glyphs in Arc's existing template picker.
public enum ViaSpaceIcons {
    public static let defaults = [
        "square.grid.2x2.fill", "square.stack.3d.up.fill", "circle.grid.3x3.fill", "square.on.square.fill",
        "triangle.fill", "bolt.fill", "star.fill", "rectangle.stack.fill",
    ]
    public static let first = SpaceIcon.symbol(defaults[0])
    // These are still available as deliberate choices in the full Icon tab.
    private static let manualOnly = ["book.fill", "leaf.fill", "tree.fill", "globe.americas.fill"]
    private static let symbols = defaults + SpaceIcon.pickerSymbols.filter { !defaults.contains($0) && !manualOnly.contains($0) }
    public static let quickPicks = symbols.prefix(32).map(SpaceIcon.symbol)

    /// Fill gaps left by deleted Spaces. After the grid is exhausted, reuse the least common glyph.
    public static func next(in spaces: [Space]) -> SpaceIcon {
        let used = spaces.compactMap { $0.viaIcon.symbol }.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let next = symbols.first { used[$0] == nil } ?? symbols.min { used[$0, default: 0] < used[$1, default: 0] }
        return next.map(SpaceIcon.symbol) ?? first
    }

    /// Match single legacy glyphs only, allowing a Unicode text/emoji presentation selector.
    public static func presented(_ icon: SpaceIcon) -> SpaceIcon {
        guard case .emoji(let emoji) = icon, let scalar = emoji.unicodeScalars.first,
              emoji.unicodeScalars.dropFirst().allSatisfy({ $0 == "\u{fe0e}" || $0 == "\u{fe0f}" }) else { return icon }
        switch scalar {
        case "🌱": return first
        case "📚", "📖", "📕", "📗", "📘", "📙", "📔": return .symbol("square.stack.3d.up.fill")
        case "🌿": return .symbol("circle.grid.3x3.fill")
        case "🍃", "🍂", "🍁", "🪴": return .symbol("square.on.square.fill")
        case "🪐": return .symbol("triangle.fill")
        default: return icon
        }
    }
}

extension Space {
    /// The original fields survive display, rename and recolouring. Only an explicit pick writes them.
    public var viaIcon: SpaceIcon {
        get { viaPrefersEmoji == true ? icon : ViaSpaceIcons.presented(icon) }
        set {
            icon = newValue
            viaPrefersEmoji = ViaSpaceIcons.presented(newValue) != newValue ? true : nil
        }
    }
}

extension TabCustomIcon {
    /// The cache key's prefix for a pick from Change Icon…'s picker (#640); nil for Remove, which goes back to
    /// the site's icon.
    public static func keyPrefix(for icon: SpaceIcon) -> String? {
        switch icon {
        case .emoji: emojiPrefix
        case .symbol: symbolPrefix
        case .image: imagePrefix
        case .none: nil
        }
    }
}
