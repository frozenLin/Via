import Foundation

/// A local display choice only. Never a login credential or a claim that a session is active.
public struct ViaGoogleIdentity: Codable, Equatable, Sendable {
    public let label: String
    public let picture: Data?

    public init?(label: String, picture: Data?) {
        let text = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf8.count <= 254, (picture?.count ?? 0) <= 256 * 1024,
              !text.unicodeScalars.contains(where: {
                  $0.properties.generalCategory == .control || $0.properties.generalCategory == .format
                      || $0.properties.generalCategory == .lineSeparator || $0.properties.generalCategory == .paragraphSeparator
              }) else { return nil }
        self.label = text
        self.picture = picture
    }

    public static func decode(_ data: Data) -> Self? {
        guard data.count <= 384 * 1024, let item = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        return Self(label: item.label, picture: item.picture)
    }

    public static let pictureName = "Google Profile Picture.png"
    public struct Source: Equatable {
        public let folder: String
        public let email: String?
        public let hasPicture: Bool
    }

    /// Accept only Chromium's own immediate profile folders and fixed photo name.
    public static func sources(_ data: Data) -> [Source] {
        guard data.count <= 4 * 1024 * 1024,
              let state = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profiles = state["profile"] as? [String: Any],
              let index = profiles["info_cache"] as? [String: [String: Any]] else { return [] }
        return index.keys.sorted().compactMap { folder in
            guard folder == "Default" || folder.hasPrefix("Profile "),
                  folder.utf8.count <= 96, !folder.contains("/"), !folder.contains("\\"),
                  let row = index[folder], let gaia = row["gaia_id"] as? String, !gaia.isEmpty else { return nil }
            let label = (row["user_name"] as? String).flatMap { Self(label: $0, picture: nil)?.label }
            let email = label.flatMap { $0.contains("@") && !$0.contains(" ") ? $0 : nil }
            return Source(folder: folder, email: email, hasPicture: row["gaia_picture_file_name"] as? String == pictureName)
        }
    }

    public static func permits(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else { return false }
        return ["www.google.com", "accounts.google.com", "myaccount.google.com", "mail.google.com",
                "calendar.google.com", "drive.google.com", "docs.google.com", "photos.google.com",
                "meet.google.com", "gemini.google.com", "keep.google.com", "contacts.google.com",
                "chat.google.com", "classroom.google.com", "notebooklm.google.com"].contains(host)
    }
}
