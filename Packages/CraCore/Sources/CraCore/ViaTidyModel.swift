import Foundation

/// Only the encoded positions and titles go to the model. Keep their exact mapping for review.
public struct ViaTidyModel: Sendable {
    public let request: TidyTabs.Request
    public let prompt: String

    public init?(_ input: TidyTabs.Request) {
        struct Page: Encodable { let id: Int; let title: String }
        // TidyTabs substitutes the hostname for a missing title. Never forward that fallback.
        let tabs = input.tabs.lazy.filter {
            !$0.title.isEmpty && ViaTabTopics.isSafeLabel($0.title)
                && ($0.host.isEmpty || !$0.title.localizedCaseInsensitiveContains($0.host))
        }.prefix(24)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        var rows: [Data] = [], bytes = 2
        for tab in tabs {
            guard let row = try? encoder.encode(Page(id: rows.count, title: tab.title)),
                  bytes + row.count <= 2048 else { break }
            rows.append(row)
            bytes += row.count + 1
        }
        guard rows.count >= 2 else { return nil }
        prompt = "[" + rows.map { String(decoding: $0, as: UTF8.self) }.joined(separator: ",") + "]"
        request = TidyTabs.Request(tabs: Array(tabs.prefix(rows.count)), existingGroups: input.existingGroups)
    }

    public func proposals(_ output: String) -> [TidyTabs.Proposal]? {
        struct Group: Decodable { let name: String; let tabs: [Int] }
        struct Response: Decodable { let groups: [Group] }
        guard output.utf8.count <= 4096,
              let response = try? JSONDecoder().decode(Response.self, from: Data(output.utf8)),
              !response.groups.isEmpty else { return nil }
        var seen = Set<Int>(), names = Set<String>()
        var result: [TidyTabs.Proposal] = []
        for group in response.groups {
            let name = group.name.trimmingCharacters(in: .whitespaces)
            let key = TidyTabs.key(name)
            guard name.utf8.count <= 72, name.count <= 24, name.contains(where: \.isLetter),
                  name.allSatisfy({ $0.isLetter || $0.isNumber || " -&".contains($0) }),
                  ViaTabTopics.isSafeLabel(name), names.insert(key).inserted,
                  !["misc", "miscellaneous", "other", "others", "其他", "其它", "未分类"].contains(key),
                  request.existingGroups.lazy.filter({ TidyTabs.key($0.name) == key }).prefix(2).count < 2,
                  group.tabs.count >= 2,
                  group.tabs.allSatisfy({ request.tabs.indices.contains($0) && seen.insert($0).inserted })
            else { return nil }
            result.append(.init(name: name, tabs: group.tabs))
        }
        return result
    }
}
