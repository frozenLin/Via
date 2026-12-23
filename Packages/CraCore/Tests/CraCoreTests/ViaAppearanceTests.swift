import CraCore
import Foundation
import Testing

struct ViaAppearanceTests {
    let work = UUID(), first = UUID(), second = UUID()
    let blue = ViaPalette.reference, green = SpaceTheme.presets[3]

    @Test func measuredChipsAndReferenceMatch() {
        #expect(ViaPalette.chips == ["#1E1E1E", "#008B5C", "#007FBC", "#625DA5", "#C98400", "#BD556A", "#CB4955", "#C95025"])
        #expect(ViaPalette(blue).chip == 2)
        #expect(ViaPalette.swatches[2].colors == blue.colors)
        #expect(ViaPalette.swatches[0].colors == ["#1E1E1E", "#1E1E1E"])
        #expect(Set((0..<8).map { ViaPalette.preset($0).colors }).count == 8)
        for (index, swatch) in ViaPalette.swatches.enumerated() {
            var palette = ViaPalette(swatch)
            palette.intensity = 0.48
            palette.noise = 0.2
            #expect(palette.chip == index)
            #expect(ViaPalette(palette.theme).chip == index)
        }
    }

    @Test func oldSettingsRemainUnchanged() throws {
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(settings.viaAppearance == nil)
        #expect(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("viaAppearance"))
    }

    @Test func profilePaletteStaysOnThisMac() {
        var prefs = ViaAppearancePreferences()
        prefs.set(green, for: work)
        var local = AppSettings()
        local.viaAppearance = prefs
        #expect(UsageStats.unreportedSettings.contains("viaAppearance"))
        #expect(UsageStats.changedSettings(local)["viaAppearance"] == nil)
        #expect(local.forSync().viaAppearance == nil)
        #expect(local.applyingSynced(AppSettings()).viaAppearance == prefs)
        #expect(AppSettings().applyingSynced(local).viaAppearance == nil)
    }

    @Test func identityOverridesAndRestoration() throws {
        var prefs = ViaAppearancePreferences()
        prefs.set(blue, for: nil)
        prefs.set(green, for: work)
        prefs.detach(first, from: work, previous: blue)
        var settings = AppSettings()
        settings.viaAppearance = prefs
        let loaded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        var result = try #require(loaded.viaAppearance)
        #expect(result.theme(for: nil) == blue)
        #expect(result.theme(for: work) == green)
        #expect(result.inherited(for: first, profile: work) == nil)
        #expect(result.inherited(for: second, profile: work) == green)
        result.reattach(first)
        #expect(result.inherited(for: first, profile: work) == green)
        result.remove(work)
        #expect(result.theme(for: work) == nil)
        #expect(result.theme(for: nil) == blue)
    }

    @Test func initialSpaceOverrideRemembersItsParent() {
        var prefs = ViaAppearancePreferences()
        prefs.detach(first, from: nil, previous: blue)
        prefs.detach(first, from: nil, previous: green)
        #expect(prefs.theme(for: nil) == blue)
        #expect(prefs.inherited(for: first, profile: nil) == nil)
        prefs.reattach(first)
        #expect(prefs.inherited(for: first, profile: nil) == blue)
    }

    @Test func solidUsesEqualStopsAndGrainIsOptional() {
        var palette = ViaPalette(blue)
        palette.flat = true
        #expect(palette.theme.colors == ["#2B4053","#2B4053"])
        #expect(!palette.theme.vibrant && !palette.theme.solid)
        #expect(palette.theme.noise == 0)
        palette.noise = 0.55
        palette.texture = .denim
        #expect(palette.theme.texture == .denim)
        #expect(palette.theme.noise == 0.55)
        palette.flat = false
        #expect(palette.theme.colors == blue.colors)
    }

    @Test func validHexAndReadableInk() {
        #expect(ViaPalette.hex("  ffcCbb ") == "#FFCCBB")
        #expect(ViaPalette.hex("#GGff33") == nil)
        #expect(ViaPalette.hex("+00005") == nil)
        #expect(ViaPalette.hex("#123") == nil)
        var palette = ViaPalette(blue)
        palette.start = "#FFFFFF"
        palette.flat = true
        #expect(!palette.theme.isDark)
    }
}
