import CraCore
import Foundation
import Testing

struct ViaPasswordScopeTests {
    let space = UUID(), tab = UUID(), work = UUID()

    private func scope(profile: UUID? = nil, name: String = "Personal", container: TabContainer? = nil,
                       incognito: Bool = false, actual: String? = nil,
                       newTab: UUID? = nil, newSpace: UUID? = nil) -> ViaPasswordScope? {
        ViaPasswordScope(space: newSpace ?? space, tab: newTab ?? tab, profile: profile, name: name,
                         container: container, incognito: incognito,
                         expectedPath: container?.directoryName ?? profile?.uuidString, actualPath: actual)
    }

    @Test func privateOrMismatchedStorageCannotPrompt() {
        #expect(scope(incognito: true) == nil)
        #expect(scope(actual: work.uuidString) == nil)
        #expect(scope(profile: work) == nil)
        #expect(scope(profile: work, actual: "another") == nil)
        let c = TabContainer(name: "Build", color: .blue, profileID: work)
        #expect(scope(container: c, actual: c.directoryName) == nil)
        #expect(scope(profile: work, container: c, actual: work.uuidString) == nil)
    }

    @Test func recheckIdentityBeforeEveryAnswer() throws {
        let original = try #require(scope())
        let other = scope(profile: work, actual: work.uuidString)
        #expect(original.label == other?.label)
        for action: PasswordSavePrompt.Answer in [.save, .notNow, .never, .dismissed] {
            #expect(original.answer(action, current: scope()) == action)
            for changed in [nil, other, scope(name: "Renamed"), scope(newTab: UUID()), scope(newSpace: UUID())] {
                #expect(original.answer(action, current: changed) == .dismissed)
            }
        }
    }

    @Test func containerAndProfileAreBothBound() throws {
        let c = TabContainer(name: "Dev", color: .blue, profileID: work)
        let d = TabContainer(name: "Dev", color: .blue, profileID: work)
        let original = try #require(scope(profile: work, container: c, actual: c.directoryName))
        #expect(original.label.contains("Personal"))
        #expect(original.label.contains("Dev"))
        #expect(!original.label.contains(c.directoryName))
        #expect(original.answer(.save, current: scope(profile: work, container: d, actual: d.directoryName)) == .dismissed)
    }

    @Test func labelsDoNotAddControlLinesOrChangeReadingDirection() throws {
        let original = try #require(scope(name: "Studio\n\u{202e}Team\u{2028}" + String(repeating: "·", count: 200)))
        #expect(original.label.contains("Studio"))
        #expect(!original.label.contains("\n"))
        #expect(!original.label.contains("\u{202e}"))
        #expect(!original.label.contains("\u{2028}"))
        #expect(original.label.count < 80)
    }
}
