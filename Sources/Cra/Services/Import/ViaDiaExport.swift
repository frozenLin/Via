import Foundation

/// Dia's Advanced → Export Data file, not general Markdown. Never load resources or
/// interpret markup from a heading. Duplicate groups and URLs are separate nodes.
enum ViaDiaExport {
    enum Failure: LocalizedError {
        case unreadable, format, limit, address

        var errorDescription: String? {
            switch self {
            case .unreadable: L10n.via("Choose a local Markdown file (.md) exported from Dia.", "请选择 Dia 导出的本地 Markdown 文件（.md）。")
            case .format: L10n.via("Incomplete file. In Dia, use Settings → Advanced → Export Data to export it again.", "文件结构不完整。请从 Dia 的 Settings → Advanced → Export Data 重新导出。")
            case .limit: L10n.via("The file is too large or has too many group levels. Nothing was imported.", "文件过大或分组层级过深。没有导入任何内容。")
            case .address: L10n.via("Check the file for invalid addresses or links with credentials, then try again.", "文件包含无效地址或带登录凭据的链接。请检查后重新导入。")
            }
        }
    }

    static func read(_ file: URL) throws -> ImportPlan {
        let limit = 16 * 1024 * 1024
        guard ["md", "markdown"].contains(file.pathExtension.lowercased()),
              let data = BrowserImportPolicy.read(file, limit: limit), !data.isEmpty else { throw Failure.unreadable }
        guard data.count <= limit else { throw Failure.limit }
        guard var text = String(data: data, encoding: .utf8), !text.contains("\0") else { throw Failure.format }
        if text.first == "\u{feff}" { text.removeFirst() }

        enum Section { case start, favorites, tabs }
        var section = Section.start
        var space: ImportedSpace?
        var groups: [ImportedItem] = []
        var plan = ImportPlan(source: "Dia", loginBindings: [:], diaExport: true)

        func closeGroups(to depth: Int) {
            while groups.count > depth {
                let item = groups.removeLast()
                if groups.isEmpty { space?.pinned.append(item) }
                else { groups[groups.count - 1].children.append(item) }
            }
        }
        func finishSpace() throws {
            guard space != nil else { return }
            guard section == .tabs else { throw Failure.format }
            closeGroups(to: 0)
            if let space {
                plan.spaces.append(space)
                plan.loginBindings?[space.historySource] = .fresh
            }
            section = .start
        }

        var rows = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let row = line.trimmingCharacters(in: .whitespaces)
            guard !row.isEmpty else { continue }
            rows += 1
            guard rows <= 30_000, row.utf8.count <= 65_536 else { throw Failure.limit }
            if row.hasPrefix("- ") {
                guard section != .start else { throw Failure.format }
                let address = String(row.dropFirst(2))
                guard !address.contains(where: { $0.isWhitespace || $0.asciiValue.map { $0 < 32 } == true }),
                      !address.contains("\\"), let parts = URLComponents(string: address),
                      let scheme = parts.scheme?.lowercased(), parts.user == nil, parts.password == nil
                else { throw Failure.address }
                if ["dia", "chrome", "about", "file", "blob", "chrome-extension"].contains(scheme) {
                    space?.skipped.append(ImportSkip(title: "Dia", url: scheme + ":", reason: .onlyInItsBrowser,
                                                    kind: section == .favorites ? .favorites : .tabs))
                    continue
                }
                guard ["http", "https"].contains(scheme), let host = parts.host, !host.isEmpty,
                      parts.url != nil, ImportedAddress.keeps(address) else { throw Failure.address }
                let item = ImportedItem(pageTitle: host, url: address)
                if section == .favorites { space?.favorites.append(item) }
                else if groups.isEmpty { space?.today.append(item) }
                else { groups[groups.count - 1].children.append(item) }
                continue
            }
            let level = row.prefix(while: { $0 == "#" }).count
            guard level > 0, row.dropFirst(level).first == " " else { throw Failure.format }
            let title = row.dropFirst(level + 1).trimmingCharacters(in: .whitespaces)
            guard !title.isEmpty, title.utf8.count <= 2048, level <= 18 else { throw Failure.limit }
            switch level {
            case 1:
                try finishSpace()
                guard plan.spaces.count < 256 else { throw Failure.limit }
                let profile = ImportedProfile(folder: "dia-export-\(plan.spaces.count + 1)", name: title)
                space = ImportedSpace(title: title, emoji: "🗂️", theme: nil, profile: profile)
            case 2:
                guard space != nil else { throw Failure.format }
                switch title.lowercased() {
                case "favorites", "favourites", "收藏", "个人收藏", "喜好项目":
                    guard section == .start else { throw Failure.format }
                    section = .favorites
                case "tabs", "标签", "标签页", "標籤頁", "分頁":
                    guard section != .tabs else { throw Failure.format }
                    section = .tabs
                default: throw Failure.format
                }
            default:
                let parentDepth = level - 3
                guard section == .tabs, parentDepth <= groups.count else { throw Failure.format }
                closeGroups(to: parentDepth)
                groups.append(ImportedItem(customTitle: title, pageTitle: title, url: nil, isFolder: true))
            }
        }
        try finishSpace()
        guard !plan.spaces.isEmpty else { throw Failure.format }
        return plan
    }
}
