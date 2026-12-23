import Foundation

/// An inherited theme is materialized on each Space so the existing sidebar, sync and
/// theme editor use exactly the same representation. Default has no profile UUID.
public struct ViaAppearancePreferences: Equatable, Codable {
    private var profiles: [String: SpaceTheme] = [:]
    private var overrides: Set<UUID> = []

    public init() {}

    public func theme(for profile: UUID?) -> SpaceTheme? {
        profiles[CommandBarProfileScope.key(profile)]
    }

    public func isDetached(_ space: UUID) -> Bool { overrides.contains(space) }

    public func inherited(for space: UUID, profile: UUID?) -> SpaceTheme? {
        isDetached(space) ? nil : theme(for: profile)
    }

    public mutating func set(_ theme: SpaceTheme, for profile: UUID?) {
        profiles[CommandBarProfileScope.key(profile)] = theme
    }

    /// Preserve the original colour even when the only Space on this profile is customized first.
    public mutating func detach(_ space: UUID, from profile: UUID?, previous: SpaceTheme) {
        if theme(for: profile) == nil { set(previous, for: profile) }
        overrides.insert(space)
    }

    public mutating func reattach(_ space: UUID) { overrides.remove(space) }

    public mutating func remove(_ profile: UUID) {
        profiles.removeValue(forKey: CommandBarProfileScope.key(profile))
    }
}

/// Editable endpoints are independent of the texture, so switching to a flat fill
/// doesn't destroy the second colour while the palette is open.
public struct ViaPalette: Equatable {
    public static let reference = SpaceTheme(colors: ["#2B4053", "#38566D"], intensity: 1, noise: 0, appearance: "dark")
    /// Dia 1.63, macOS dark appearance, in the order of its Profile palette.
    public static let chips = ["#1E1E1E", "#008B5C", "#007FBC", "#625DA5", "#C98400", "#BD556A", "#CB4955", "#C95025"]
    public static let swatches: [SpaceTheme] = chips.enumerated().map { index, hex in
        if index == 2 { return reference }
        // Only the blue gradient has direct top/bottom samples. For the other tints
        // project each chip's RGB proportions onto the measured blue luminance range.
        guard index != 0, let rgb = HexColor.components(hex) else {
            return SpaceTheme(colors: [hex, hex], intensity: 1, noise: 0, appearance: "dark")
        }
        let channels = [rgb.r, rgb.g, rgb.b]
        let brightest = max(rgb.r, rgb.g, rgb.b)
        func stop(_ base: Double, _ peak: Double) -> String {
            "#" + channels.map { String(format: "%02X", Int((base + (peak - base) * $0 / brightest).rounded())) }.joined()
        }
        return SpaceTheme(colors: [stop(43, 83), stop(56, 109)], intensity: 1, noise: 0, appearance: "dark")
    }

    /// Use blue for Default. Assign distinct colours to subsequent profiles before reusing one.
    public static func preset(_ index: Int) -> SpaceTheme {
        let order = [2, 1, 3, 4, 5, 6, 7, 0]
        return swatches[order[max(0, index) % order.count]]
    }

    public var chip: Int? {
        Self.swatches.firstIndex { $0.colors.first == start && (flat || $0.colors.last == end) }
    }
    public var start, end: String
    public var flat: Bool
    public var intensity, noise: Double
    public var texture: ThemeOverlay

    public init(_ theme: SpaceTheme) {
        let first = theme.colors.first.flatMap(Self.hex) ?? "#2B4053"
        let second = theme.colors.dropFirst().first.flatMap(Self.hex) ?? first
        start = first
        flat = first == second || theme.solid
        end = flat ? "#38566D" : second
        intensity = theme.intensity
        noise = theme.noise
        texture = theme.texture
    }

    public static func hex(_ input: String) -> String? {
        var code = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.first == "#" { code.removeFirst() }
        guard code.utf8.count == 6, code.allSatisfy(\.isHexDigit) else { return nil }
        return "#" + code.uppercased()
    }

    public var theme: SpaceTheme {
        // Arc's solid flag blends a translucent system material. Two identical
        // stops draw a genuinely uniform opaque background instead.
        let colors = [start, flat ? start : end]
        let dark = (HexColor.luminance(start) ?? 0) < 0.45
        var value = SpaceTheme(colors: colors, intensity: intensity, noise: noise,
                               appearance: dark ? "dark" : "light", accent: start, key: colors)
        value.texture = texture
        return value
    }
}
