#if os(macOS)
import Foundation

/// The signed release's viewer declarations drive both Finder admission and the settings choices.
public struct ViaDefaultHandlers: Sendable {
    public struct Group: Sendable {
        public let name: String
        public let identifiers: [String]
    }

    public let groups: [Group]
    private let extensions: Set<String>
    public var identifiers: [String] { groups.flatMap(\.identifiers) }

    public init(_ declarations: Any?) {
        var suffixes = Set<String>(), seen = Set<String>()
        groups = (declarations as? [[String: Any]] ?? []).compactMap { row in
            guard let name = row["CFBundleTypeName"] as? String,
                  ["HTML", "PDF", "Markdown", "CSV", "Office", "Images", "Videos"].contains(name),
                  row["CFBundleTypeRole"] as? String == "Viewer", row["LSHandlerRank"] as? String == "Alternate",
                  let keys = row["CFBundleTypeExtensions"] as? [String], !keys.isEmpty,
                  let types = row["LSItemContentTypes"] as? [String], !types.isEmpty else { return nil }
            suffixes.formUnion(keys)
            return Group(name: name, identifiers: types.filter { seen.insert($0).inserted })
        }
        extensions = suffixes
    }

    public func accepts(_ url: URL) -> Bool {
        guard url.isFileURL, url.baseURL == nil, url.user == nil, url.password == nil, url.port == nil,
              ["", "localhost"].contains(url.host?.lowercased() ?? ""),
              url.query == nil, url.fragment == nil, extensions.contains(url.pathExtension.lowercased()),
              url.path.hasPrefix("/"), !url.path.hasPrefix("//"), !url.path.contains("\0"),
              let values = try? url.resourceValues(forKeys: [.volumeIsLocalKey, .isRegularFileKey, .isReadableKey,
                                                             .isAliasFileKey, .isSymbolicLinkKey]) else { return false }
        return values.volumeIsLocal == true && values.isRegularFile == true && values.isReadable == true
            && values.isAliasFile != true && values.isSymbolicLink != true
    }

    public static func acceptsLink(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    /// One confirmation can cover related types. Stop at the first refusal or unverified assignment.
    @MainActor
    public static func assign<Item>(_ items: [Item], to app: URL, current: (Item) -> URL?,
                                    change: (Item) async throws -> Void) async -> Bool {
        for item in items where !matches(current(item), app: app) {
            guard !Task.isCancelled else { return false }
            do { try await change(item) } catch { return false }
            guard matches(current(item), app: app) else { return false }
        }
        return true
    }

    /// More than one release with the same bundle ID can be registered with LaunchServices.
    public static func matches(_ handler: URL?, app: URL) -> Bool {
        handler?.standardizedFileURL.path == app.standardizedFileURL.path
    }
}
#endif
