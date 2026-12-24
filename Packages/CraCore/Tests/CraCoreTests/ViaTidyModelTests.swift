import CraCore
import Foundation
import Testing

struct ViaTidyModelTests {
    private func request(_ titles: [String], groups: [String] = []) throws -> TidyTabs.Request {
        let tabs = titles.map { TidyTabs.Tab(id: UUID(), title: $0, host: "hidden.test") }
        let existing = groups.map { TidyTabs.ExistingGroup(id: UUID(), name: $0) }
        return try #require(TidyTabs.request(tabs: tabs, existingGroups: existing, maximumBytes: TidyTabs.maximumPromptBytes))
    }

    @Test func onlySafeTitlesWithDenseIDs() throws {
        let input = try request(["", "ROS导航", "Sign in", "hidden.test/guide", "Nav2"], groups: ["Robotics"])
        let model = try #require(ViaTidyModel(input))
        #expect(model.prompt == #"[{"id":0,"title":"ROS导航"},{"id":1,"title":"Nav2"}]"#)
        #expect(model.request.tabIDs == [input.tabIDs[1], input.tabIDs[4]])
        let suggestions = try #require(model.proposals(#"{"groups":[{"name":"Robotics","tabs":[1,0]}]}"#))
        #expect(model.request.plan(suggestions).joins == [input.existingGroups[0].id: [0, 1]])
        let empty = try request(["", "Sign in", "Linux"])
        #expect(ViaTidyModel(empty) == nil)
    }

    @Test func byteAndPageLimitsPreservePositions() throws {
        // An unbroken 48-character string hits the token privacy filter before batching.
        let blocked = try request(Array(repeating: String(repeating: "编译", count: 24), count: 3))
        #expect(ViaTidyModel(blocked) == nil)
        for title in ["Linux", String(repeating: "编译 模块 ", count: 10)] {
            let input = try request(Array(repeating: title, count: 48))
            let model = try #require(ViaTidyModel(input))
            #expect(model.prompt.utf8.count <= 2048)
            #expect(title == "Linux" ? model.request.tabs.count == 24 : model.request.tabs.count < 24)
            #expect(model.request.tabIDs == Array(input.tabIDs.prefix(model.request.tabs.count)))
        }
    }

    @Test func rejectsUnsafeOrAmbiguousOutput() throws {
        let input = try request(["ROS2", "Nav2", "Figma", "Sketch"], groups: ["Dev", "dev"])
        let model = try #require(ViaTidyModel(input))
        for bad in [
            #"{"name":"A","tabs":[0]}"#, #"{"name":"A","tabs":[0,0]}"#,
            #"{"name":"A","tabs":[-1,0]}"#, #"{"name":"A","tabs":[1,4]}"#,
            #"{"name":"A","tabs":[0,1]},{"name":"B","tabs":[1,2]}"#,
            #"{"name":"A","tabs":[0,1]},{"name":"a","tabs":[2,3]}"#,
            #"{"name":"Dev","tabs":[0,1]}"#, #"{"name":"其他","tabs":[0,1]}"#,
            #"{"name":"Passwords","tabs":[0,1]}"#, #"{"name":"hidden.test","tabs":[0,1]}"#,
            #"{"name":"L\u202Eab","tabs":[0,1]}"#, #"{"name":"Group\nname","tabs":[0,1]}"#
        ] {
            #expect(model.proposals("{\"groups\":[" + bad + "]}") == nil)
        }
        #expect(model.proposals("bad data") == nil)
        #expect(model.proposals(#"{"groups":[{"name":"机器人","tabs":[0,1]}]}"#) == [.init(name: "机器人", tabs: [0, 1])])
    }
}
