import CraCore
import Foundation
import Testing

struct ViaPasswordScopeTests {
    let space = UUID(), tab = UUID(), work = UUID()

    private func scope(profile: UUID? = nil, name: String = "Personal", container: TabContainer? = nil,
                       incognito: Bool = false, actual: String? = nil,
                       newTab: UUID? = nil, newSpace: UUID? = nil) -> ViaPasswordScope? {
        ViaPasswordScope(space: newSpace ?? space, tab: newTab ?? tab, profile: profile, defaultName: name,
                         profiles: [BrowserProfile(id: work, name: name)], containerID: container?.id,
                         containers: container.map { [$0] } ?? [], incognito: incognito,
                         expectedPath: container?.directoryName ?? profile?.uuidString, actualPath: actual)
    }

    @Test func privateOrMismatchedStorageCannotPrompt() {
        #expect(scope(incognito: true) == nil)
        #expect(scope(actual: work.uuidString) == nil)
        #expect(ViaPasswordScope(space: space, tab: tab, profile: work, defaultName: "Test",
                                 profiles: [BrowserProfile(id: work, name: "Work")], containerID: nil,
                                 containers: [], incognito: false, expectedPath: "", actualPath: "") == nil)
        #expect(scope(profile: work) == nil)
        #expect(scope(profile: work, actual: "another") == nil)
        let c = TabContainer(name: "Build", color: .blue, profileID: work)
        #expect(scope(container: c, actual: c.directoryName) == nil)
        #expect(scope(profile: work, container: c, actual: work.uuidString) == nil)
    }

    @Test func recheckIdentityBeforeEveryAnswer() throws {
        let original = try #require(scope())
        let other = scope(profile: work, actual: work.uuidString)
        #expect(original.label != other?.label)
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

    @Test func sameNamedDestinationsHaveDistinctLabelsAndRecheckOrdering() throws {
        let prefix = String(repeating: "A", count: 41)
        let a = BrowserProfile(id: work, name: prefix + " a")
        let b = BrowserProfile(id: UUID(), name: prefix + " b")
        let c = TabContainer(name: "Dev", color: .blue, profileID: work)
        let d = TabContainer(name: "dev", color: .blue, profileID: work)
        let other = TabContainer(name: "Dev", color: .red, profileID: b.id)
        func target(_ profiles: [BrowserProfile], _ containers: [TabContainer]) -> ViaPasswordScope? {
            ViaPasswordScope(space: space, tab: tab, profile: work, defaultName: "Home",
                             profiles: profiles, containerID: c.id, containers: containers, incognito: false,
                             expectedPath: c.directoryName, actualPath: c.directoryName)
        }
        let original = try #require(target([a, b], [other, c, d]))
        #expect(original.label.hasPrefix("Profile 2 · "))
        #expect(original.label.hasSuffix("\n容器 1 · Dev"))
        #expect(original.answer(.save, current: target([b, a], [c, d])) == .dismissed)
        #expect(original.answer(.never, current: target([a, b], [d, c])) == .dismissed)
        #expect(target([a], [c, other])?.label.hasSuffix("\n容器 · Dev") == true)
        #expect(target([a, a], [c]) == nil)
        #expect(target([b], [c]) == nil)
        #expect(target([a], [other]) == nil)
        #expect(target([a], [c, c]) == nil)
        let collision = TabContainer(id: c.id, name: "Different", color: .red, profileID: b.id)
        #expect(target([a, b], [c, collision]) == nil)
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
