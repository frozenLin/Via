import Foundation

/// Via exposes metadata through an independent, *closed* protocol. It has no method to approve a change.
public enum ViaAgentPolicy {
    public struct Access {
        public let history: Bool
        public let bookmarks: Bool
        public init(history: Bool = false, bookmarks: Bool = false) {
            self.history = history
            self.bookmarks = bookmarks
        }
    }

    public enum Request {
        case spaces, tabs(String), history(String), bookmarks(String), propose(Group)
    }

    public struct Group: Decodable {
        public let revision: UUID
        public let name: String
        public let tabs: [UUID]
        public init(revision: UUID, name: String, tabs: [UUID]) {
            self.revision = revision
            self.name = name
            self.tabs = tabs
        }
    }

    public static let limit = 8192
    private static let hidden = CharacterSet.controlCharacters.union(.newlines).union(.illegalCharacters)

    public static func decode(_ bytes: Data, access: Access) -> Request? {
        guard bytes.count <= limit, let data = try? JSONSerialization.jsonObject(with: bytes) as? [String:Any],
              let op = data["op"] as? String else { return nil }
        let keys = Set(data.keys)
        if op == "propose", keys == ["op", "revision", "name", "tabs"],
           let group = try? JSONDecoder().decode(Group.self, from: bytes) { return .propose(group) }
        guard keys == ["op"] || keys == ["op","query"] && data["query"] is String else { return nil }
        let q = (data["query"] as? String) ?? ""
        guard q.utf8.count <= 128, q.rangeOfCharacter(from: hidden) == nil else { return nil }
        switch op {
        case "spaces" where keys == ["op"]: return .spaces
        case "tabs": return .tabs(q)
        case "history" where access.history: return .history(q)
        case "bookmarks" where access.bookmarks: return .bookmarks(q)
        default: return nil
        }
    }

    /// No raw URL, title, path, fragment, query, or credentials go on the wire. Reject synthetic pages too.
    public static func origin(_ url: String) -> String? {
        guard url.utf8.count <= 32768,
              let u = URL(string:url, encodingInvalidCharacters:false), let scheme = u.scheme?.lowercased(),
              ["https", "http"].contains(scheme), u.user == nil, u.password == nil,
              let host = u.host(percentEncoded:true)?.lowercased(), (1...253).contains(host.utf8.count),
              host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || ".-:[]".utf8.contains($0) }),
              (1...65535).contains(u.port ?? 80) else { return nil }
        return scheme + "://" + host + (u.port.map { ":\($0)" } ?? "")
    }

    public static func historySite(_ entry: HistoryEntry, profile: UUID?) -> String? {
        CommandBarProfileScope.suggests(entry, on: profile) ? origin(entry.url) : nil
    }

    /// Chromium mirrors the sidebar in Bookmarks. Its nodes carry cra.sidebar. Independent nodes at
    /// the same address are distinct bookmarks and remain separate.
    public static func extraBookmarks(_ data: Data) -> [String] {
        guard let file = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let roots = file["roots"] as? [String:Any] else { return [] }
        var sites = [String]()
        func walk(_ node: [String:Any], _ depth: Int) {
            guard depth <= 48 else { return }
            if let url = node["url"] as? String, node["type"] as? String == "url",
               (node["meta_info"] as? [String:Any])?["cra.sidebar"] == nil, let site = origin(url) {
                sites.append(site)
            }
            for child in node["children"] as? [[String:Any]] ?? [] { walk(child, depth + 1) }
        }
        for key in ["bookmark_bar", "other", "synced"] {
            if let root = roots[key] as? [String:Any] { walk(root, 0) }
        }
        return sites
    }

    /// Internal-only state for change detection and the local review sheet. Deliberately not Encodable.
    public struct Tab: Equatable {
        public let id: UUID
        public var url: String
        public let title: String
        public let loose: Bool
        public init(id: UUID, url: String, title: String, loose: Bool) {
            self.id = id
            self.url = url
            self.title = title
            self.loose = loose
        }
    }

    public struct Ticket {
        public let id = UUID()
        public let rows: [Tab]
        public init(rows: [Tab]) { self.rows = rows }

        /// Only loose Today tabs from the last response can be grouped. Keep their visible order,
        /// irrespective of the order selected by the client.
        public func plan(_ request: Group, live: [Tab], expired: Bool) -> TidyTabs.Plan? {
            let ids = Set(request.tabs)
            guard !expired, request.revision == id, rows == live,
                  (2...12).contains(ids.count), ids.count == request.tabs.count,
                  !request.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  request.name.count <= 32, request.name.utf8.count <= 128,
                  request.name.rangeOfCharacter(from: hidden) == nil else { return nil }
            let indices = rows.indices.filter { rows[$0].loose && ids.contains(rows[$0].id) && origin(rows[$0].url) != nil }
            guard indices.count == ids.count else { return nil }
            return .init(newGroups:[.init(name:request.name, tabs:indices)], joins:[:])
        }
    }
}
