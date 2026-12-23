import Foundation

/// A bounded, read-only outline of ROS interface declarations. Never resolves packages.
public enum ViaROSInterface {
    public struct Field: Encodable, Sendable {
        public let type, name, value, comment: String
    }

    public static func sections(_ fileExtension: String, _ text: String) -> [[Field]]? {
        guard let expected = ["msg":1, "srv":2, "action":3][fileExtension.lowercased()],
              text.utf8.count <= 65536 else { return nil }
        var result = [[Field]()]
        var comments = [String]()
        var count = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let mark = commentStart(line)
            let body = line[..<mark].trimmingCharacters(in: .whitespaces)
            let note = line[mark...].dropFirst().trimmingCharacters(in: .whitespaces)
            if !note.isEmpty { comments.append(note) }
            if body.isEmpty { continue }
            defer { comments.removeAll(keepingCapacity: true) }
            if body == "---" {
                guard result.count < expected else { return nil }
                result.append([])
                continue
            }
            let pair = body.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard count < 1024, pair.count == 2,
                  pair[0].range(of: #"^[a-zA-Z][\w/]*(?:<=\d+)?(?:\[(?:(?:<=)?\d+)?\])?$"#,
                                options: .regularExpression) != nil else { return nil }
            let declaration = pair[1].trimmingCharacters(in: .whitespaces)
            let name = declaration.prefix { !$0.isWhitespace && $0 != "=" }
            guard name.range(of: #"^[A-Za-z][A-Za-z0-9_]*$"#, options: .regularExpression) != nil else { return nil }
            let value = declaration.dropFirst(name.count).trimmingCharacters(in: .whitespaces)
            result[result.count-1].append(Field(type: String(pair[0]), name: String(name), value: value,
                                               comment: comments.joined(separator: "\n")))
            count += 1
        }
        return result.count == expected ? result : nil
    }

    // A hash inside a quoted string or list item is part of the default value.
    private static func commentStart(_ line: Substring) -> String.Index {
        var quote: Character?
        var escaped = false
        for i in line.indices {
            let c = line[i]
            if escaped { escaped = false }
            else if let open = quote {
                if c == "\\" { escaped = true }
                else if c == open { quote = nil }
            } else if c == "'" || c == "\"" { quote = c }
            else if c == "#" { return i }
        }
        return line.endIndex
    }
}
