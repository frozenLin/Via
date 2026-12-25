import Foundation

/// Only local display metadata. The owner always identifies the original Chromium
/// profile, even when several other profiles choose the same shortcut.
public struct ViaGoogleDirectory: Codable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Sendable {
        public let id: UUID
        public let owner: UUID?
        public var identity: ViaGoogleIdentity
    }

    public static let byteLimit = 16 * 1024 * 1024
    public private(set) var entries: [Entry] = []
    private var primary: [String: UUID] = [:]

    public init() {}

    private static func key(_ profile: UUID?) -> String { profile?.uuidString ?? "Default" }

    public func entry(for profile: UUID?) -> Entry? {
        guard let id = primary[Self.key(profile)] else { return nil }
        return entries.first { $0.id == id }
    }

    public func matching(_ label: String, owner: UUID?) -> Entry? {
        entries.first { $0.owner == owner && $0.identity.label.caseInsensitiveCompare(label) == .orderedSame }
    }

    @discardableResult
    public mutating func remember(_ identity: ViaGoogleIdentity, owner: UUID?, id: UUID = UUID()) -> UUID {
        let record: UUID
        if let prior = matching(identity.label, owner: owner),
           let index = entries.firstIndex(where: { $0.id == prior.id }) {
            entries[index].identity = ViaGoogleIdentity(label: identity.label, picture: identity.picture ?? prior.identity.picture) ?? identity
            record = entries[index].id
        } else {
            entries.append(Entry(id: id, owner: owner, identity: identity))
            record = id
        }
        primary[Self.key(owner)] = record
        return record
    }

    public mutating func set(_ id: UUID?, for profile: UUID?) -> Bool {
        guard id == nil || entries.contains(where: { $0.id == id }) else { return false }
        primary[Self.key(profile)] = id
        return true
    }

    public mutating func forget(_ id: UUID) {
        entries.removeAll { $0.id == id }
        primary = primary.filter { $0.value != id }
    }

    public mutating func remove(profile: UUID) {
        primary[Self.key(profile)] = nil
        for entry in entries where entry.owner == profile { forget(entry.id) }
    }

    public static func decode(_ data: Data) -> Self? {
        guard data.count <= byteLimit, let book = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        let ids = Set(book.entries.map(\.id))
        guard ids.count == book.entries.count,
              book.entries.allSatisfy({ ViaGoogleIdentity(label: $0.identity.label, picture: $0.identity.picture) == $0.identity }),
              book.primary.allSatisfy({ ($0.key == "Default" || UUID(uuidString: $0.key) != nil) && ids.contains($0.value) })
        else { return nil }
        return book
    }

    /// Never transfer a deep link, OAuth request, fragment, or account hint to another profile.
    public static func home(_ address: String) -> String? {
        guard let origin = ViaAgentPolicy.origin(address), origin.hasPrefix("https://"),
              let url = URL(string: origin), !ViaGoogleIdentity.permits(url) else { return nil }
        return origin + "/"
    }
}
