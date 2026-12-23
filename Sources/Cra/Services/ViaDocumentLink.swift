import Foundation

/// Relative paths only. Resolve each component before continuing so symlinks never expand the grant.
enum ViaDocumentLink {
    static func resolve(_ path: String, under directory: URL) -> URL? {
        guard directory.isFileURL, !path.isEmpty, path.utf8.count <= 4096,
              !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":"),
              path.rangeOfCharacter(from:.controlCharacters) == nil else { return nil }
        var candidate = directory.resolvingSymlinksInPath()
        for part in path.split(separator:"/") where part != "." {
            guard part != "..", !part.hasPrefix(".") else { return nil }
            candidate.appendPathComponent(String(part))
            guard let values = try? candidate.resourceValues(forKeys:[.isSymbolicLinkKey,.isAliasFileKey]),
                  values.isSymbolicLink != true, values.isAliasFile != true else { return nil }
        }
        let values = try? candidate.resourceValues(forKeys:[.isRegularFileKey,.volumeIsLocalKey])
        guard values?.isRegularFile == true, values?.volumeIsLocal == true else { return nil }
        return candidate
    }
}
