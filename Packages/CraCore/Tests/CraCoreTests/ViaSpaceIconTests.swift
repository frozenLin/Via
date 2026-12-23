import CraCore
import Foundation
import Testing

struct ViaSpaceIconTests {
    @Test(arguments: [
        ("🌱", "square.grid.2x2.fill"), ("📚", "square.stack.3d.up.fill"), ("📖", "square.stack.3d.up.fill"),
        ("📘", "square.stack.3d.up.fill"), ("🌿", "circle.grid.3x3.fill"), ("🍃", "square.on.square.fill"),
        ("🪐", "triangle.fill"), ("🍃\u{fe0f}", "square.on.square.fill"),
    ])
    func onlyProjectsKnownDefaults(emoji: String, symbol: String) throws {
        let space = SpaceIconTests.space(emoji: emoji, symbol: nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let before = try encoder.encode(space)
        #expect(space.viaIcon == .symbol(symbol))
        #expect(SpaceIcon.pickerSymbols.contains(symbol))
        #expect(space.icon == .emoji(emoji))
        #expect(try encoder.encode(space) == before)
        #expect(!String(decoding: before, as: UTF8.self).contains("viaPrefersEmoji"))
    }

    @Test func explicitEmojiSurvivesRestartAndOtherEdits() throws {
        var space = SidebarDocument.fresh().spaces[0]
        #expect(space.viaIcon == ViaSpaceIcons.first)
        space.viaIcon = .emoji("🌱")
        space.rename(to: "Home")
        let data = try JSONEncoder().encode(space)
        var restored = try JSONDecoder().decode(Space.self, from: data)
        #expect(restored.icon == .emoji("🌱"))
        #expect(restored.viaIcon == .emoji("🌱"))
        restored.viaIcon = .symbol("star.fill")
        #expect(restored.icon == .symbol("star.fill"))
        restored.viaIcon = .none
        #expect(restored.viaIcon == .none)
        restored.icon = .emoji("📚")
        #expect(restored.viaIcon == .symbol("square.stack.3d.up.fill"))
    }

    @Test func leavesCustomIconsAndTintIntact() {
        var space = SpaceIconTests.space(emoji: "🌱", symbol: "custom")
        #expect(space.viaIcon == .symbol("custom"))
        space.icon = .symbol("leaf.fill")
        #expect(space.viaIcon == .symbol("leaf.fill"))
        for emoji in ["🦊", "🌱📚", "🧑‍💻", "👨‍👩‍👦", "🍃 notes"] {
            space.icon = .emoji(emoji)
            #expect(space.viaIcon == space.icon)
        }
        space.icon = .image(Data([1, 2, 3]))
        space.iconImageTinted = true
        #expect(space.viaIcon == space.icon && space.tintsIconImage)
        space.viaIcon = .emoji("📚")
        #expect(space.viaIcon == .emoji("📚") && !space.tintsIconImage)
    }

    @Test func newSpacesAvoidExistingAndProjectedSymbols() throws {
        let unwanted = ["book.fill", "leaf.fill", "tree.fill", "globe.americas.fill"]
        #expect(Set(ViaSpaceIcons.quickPicks.compactMap(\.symbol)).isDisjoint(with: unwanted))
        #expect(Set(ViaSpaceIcons.defaults).isSubset(of: ArcSpaceIcon.picker.map(\.symbol)))
        var spaces = [SpaceIconTests.space(emoji: "🌱", symbol: nil), SpaceIconTests.space(emoji: "📚", symbol: nil)]
        for _ in 0..<32 {
            let next = ViaSpaceIcons.next(in: spaces)
            #expect(!spaces.contains { $0.viaIcon == next })
            let symbol = try #require(next.symbol)
            #expect(SpaceIcon.pickerSymbols.contains(symbol) && !unwanted.contains(symbol))
            spaces.append(SpaceIconTests.space(emoji: "", symbol: symbol))
        }
        let full = SpaceIcon.pickerSymbols.map { SpaceIconTests.space(emoji: "", symbol: $0) }
        #expect(ViaSpaceIcons.next(in: full).symbol != nil)
    }
}
