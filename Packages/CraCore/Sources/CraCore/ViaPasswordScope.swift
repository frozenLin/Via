import Foundation

/// A save answer must still belong to the same tab, space and Chromium profile.
public struct ViaPasswordScope: Equatable, Sendable {
    private let space: UUID
    private let tab: UUID?
    private let profile: UUID?
    private let containerID: UUID?
    public let label: String

    public init?(space: UUID, tab: UUID?, profile: UUID?, name: String, container: TabContainer?,
                 incognito: Bool, expectedPath: String?, actualPath: String?) {
        guard !incognito, expectedPath == actualPath,
              (expectedPath == nil) == (profile == nil && container == nil),
              container == nil || container?.profileID == profile else { return nil }
        self.space = space
        self.tab = tab
        self.profile = profile
        containerID = container?.id
        label = "Profile · " + Self.display(name) + (container.map { "   /   容器 · " + Self.display($0.name) } ?? "")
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
