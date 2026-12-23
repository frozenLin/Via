import SwiftUI

/// Via uses the same folded V as its Dock tile, without the tile background.
struct BrandMark: View {
    var size: CGFloat = 48
    var mono = false

    // Also compiled by the standalone dialog harness without the app launch module.
    private static let via = Bundle.main.object(forInfoDictionaryKey: "ViaEngineMode") != nil
    private static let colour: NSImage? = load(via ? "via-mark" : "cra-mark@2x")
    /// The colour mark for AppKit views (the home page).
    static var image: NSImage? { colour }
    private static let monoImage: NSImage? = load(via ? "via-mark-mono" : "cra-mark-mono")

    private static func load(_ name: String) -> NSImage? {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "brand") else { return nil }
        return NSImage(contentsOf: url)
    }

    var body: some View {
        if let img = mono ? BrandMark.monoImage : BrandMark.colour {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityLabel(Self.via ? "Via" : "Cra")
        }
    }
}
