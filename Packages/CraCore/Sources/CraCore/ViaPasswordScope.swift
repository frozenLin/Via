import Foundation

/// A save answer must still belong to the same tab, space and Chromium profile.
public struct ViaPasswordScope: Equatable, Sendable {
    private let space: UUID
    private let tab: UUID?
    private let profile: UUID?
    private let containerID: UUID?
    public let label: String

    public init?(space: UUID, tab: UUID?, profile: UUID?, defaultName: String, profiles: [BrowserProfile],
                 containerID: UUID?, containers: [TabContainer], incognito: Bool,
                 expectedPath: String?, actualPath: String?) {
        guard !incognito, expectedPath == actualPath, expectedPath != "",
              (expectedPath == nil) == (profile == nil && containerID == nil) else { return nil }
        let owners: [(UUID?, String)] = [(nil, defaultName)] + profiles.map { ($0.id, $0.name) }
        guard var label = Self.destination("Profile", id: profile, in: owners) else { return nil }
        if let containerID {
            // Chromium names the folder after the container ID alone, across all profiles.
            guard containers.lazy.filter({ $0.id == containerID }).count == 1 else { return nil }
            let available = SpaceContainerRule.containers(forProfile: profile, in: containers)
            guard let row = Self.destination("容器", id: containerID, in: available.map { ($0.id, $0.name) }) else { return nil }
            label += "\n" + row
        }
        self.space = space
        self.tab = tab
        self.profile = profile
        self.containerID = containerID
        self.label = label
    }

    /// Number colliding labels in picker order, including collisions after shortening.
    /// Keep the ordinal outside the editable name. Rebuild it when the sheet answers.
    private static func destination(_ kind: String, id: UUID?, in entries: [(UUID?, String)]) -> String? {
        let matches = entries.indices.filter { entries[$0].0 == id }
        guard matches.count == 1, let index = matches.first else { return nil }
        let name = display(entries[index].1)
        let duplicate = entries.indices.contains {
            $0 != index && display(entries[$0].1).caseInsensitiveCompare(name) == .orderedSame
        }
        return (duplicate ? "\(kind) \(index + 1)" : kind) + " · " + name
    }

    /// Never allow an imported profile name to add another line or reverse the text of the prompt.
    private static func display(_ name: String) -> String {
        let clean = name.components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        guard !clean.isEmpty else { return "—" }
        return clean.count > 40 ? String(clean.prefix(39)) + "…" : clean
    }

    public func answer(_ answer: PasswordSavePrompt.Answer, current: Self?) -> PasswordSavePrompt.Answer {
        self == current ? answer : .dismissed
    }
}
