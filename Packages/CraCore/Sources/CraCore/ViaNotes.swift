#if os(macOS)
import Darwin
import Foundation

/// One sheet owns one immutable scope. The browser already holds ViaStorage's exclusive
/// profile lock. A single queue also orders writes from different windows in this process.
public final class ViaNotebook: @unchecked Sendable {
    public struct Scope: Equatable, Sendable {
        let profile: String
        let space: UUID

        public init?(profile: UUID?, space: UUID, active: Bool, standaloneWindow: Bool, standaloneSpace: Bool) {
            guard active, !standaloneWindow, !standaloneSpace else { return nil }
            self.profile = profile?.uuidString ?? "default"
            self.space = space
        }
    }

    /// A nil ID denotes the Space itself. Each split uses its parent UUID, never a page URL.
    public struct Note: Codable, Identifiable, Equatable, Sendable {
        public let id: UUID?
        public let markdown: String
        public let modified: Date

        public var title: String {
            let first = markdown.split(maxSplits: 1, whereSeparator: \.isNewline).first ?? ""
            return String(first.prefix(80)).trimmingCharacters(in: CharacterSet(charactersIn: "# \t"))
        }
    }

    public struct Edit: Sendable {
        let id: UUID?
        let markdown: String

        public init(id: UUID?, markdown: String) {
            self.id = id
            self.markdown = markdown
        }
    }

    public enum Failure: Error { case unavailable, conflict, tooLarge }
    public static let noteLimit = 128 * 1024
    private static let fileLimit = 4 * 1024 * 1024
    private static let queue = DispatchQueue(label: "Via.Notebooks", qos: .utility)
    private let root: URL
    private let scope: Scope
    private var name: String { "via-notes-\(scope.profile)-\(scope.space.uuidString).json" }
    private var previous: [Note]? // Only accessed on queue.

    public init(root: URL, scope: Scope) {
        self.root = root
        self.scope = scope
    }

    public static func rows(_ notes: [Note], currentSplit: UUID?, query: String) -> [Note] {
        let pinned: [UUID?] = currentSplit == nil ? [nil] : [currentSplit, nil]
        let top = pinned.map { id in
            notes.first { $0.id == id } ?? Note(id: id, markdown: "", modified: .distantPast)
        }
        let rest = notes.filter { !pinned.contains($0.id) }.sorted { $0.modified > $1.modified }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return (top + rest).filter { term.isEmpty || $0.markdown.localizedStandardContains(term) }
    }

    public struct Block: Sendable {
        public enum Kind: Equatable, Sendable { case text, heading(Int), code, quote }
        public let kind: Kind
        public let text: AttributedString
    }

    /// Parse locally. Retain labels and alt text, never hand a URL to the display layer.
    public static func preview(_ markdown: String) -> [Block] {
        var text = (try? AttributedString(markdown: markdown)) ?? AttributedString(markdown)
        text.link = nil
        text.imageURL = nil
        return text.runs[\.presentationIntent].map { intent, range in
            var kind = Block.Kind.text
            var prefix = ""
            for component in intent?.components ?? [] {
                switch component.kind {
                case .header(let level): kind = .heading(level)
                case .codeBlock: kind = .code
                case .blockQuote: kind = .quote
                case .listItem(let n) where prefix.isEmpty: prefix = "\(n). "
                case .unorderedList: prefix = "• "
                default: break
                }
            }
            return Block(kind: kind, text: AttributedString(prefix) + text[range])
        }
    }

    public func update(_ edit: Edit? = nil, completion: @escaping @Sendable (Result<[Note], Error>) -> Void) {
        Self.queue.async { completion(Result { try self.apply(edit) }) }
    }

    /// For switching targets, closing the sheet and terminating. Wait for any queued save.
    public func flush(_ edit: Edit? = nil) throws -> [Note] {
        try Self.queue.sync { try apply(edit) }
    }

    private struct Archive: Codable {
        let version: Int
        let scope: String
        let notes: [Note]
    }

    private func apply(_ edit: Edit?) throws -> [Note] {
        let fd = Darwin.open(root.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o777 == 0o700 else {
            throw Failure.unavailable
        }
        var notes = try read(fd)
        if let edit {
            guard let previous else { throw Failure.unavailable }
            guard edit.markdown.utf8.count <= Self.noteLimit else { throw Failure.tooLarge }
            let current = notes.first { $0.id == edit.id }
            guard previous.first(where: { $0.id == edit.id }) == current else { throw Failure.conflict }
            if !(current?.markdown ?? "").utf8.elementsEqual(edit.markdown.utf8) {
                notes.removeAll { $0.id == edit.id }
                if !edit.markdown.isEmpty {
                    notes.append(Note(id: edit.id, markdown: edit.markdown, modified: Date()))
                }
                try write(notes, to: fd)
            }
        }
        previous = notes
        return notes
    }

    private func read(_ root: Int32) throws -> [Note] {
        let fd = openat(root, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        if fd < 0, errno == ENOENT { return [] }
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1,
              info.st_uid == geteuid(), info.st_mode & 0o777 == 0o600,
              info.st_size > 0, info.st_size <= Self.fileLimit else { throw Failure.unavailable }
        var data = Data(count: Int(info.st_size))
        guard data.withUnsafeMutableBytes({ pread(fd, $0.baseAddress, $0.count, 0) }) == info.st_size,
              let file = try? JSONDecoder().decode(Archive.self, from: data),
              file.version == 1, file.scope == name, Set(file.notes.map(\.id)).count == file.notes.count,
              file.notes.allSatisfy({ !$0.markdown.isEmpty && $0.markdown.utf8.count <= Self.noteLimit })
        else { throw Failure.unavailable }
        return file.notes
    }

    private func write(_ notes: [Note], to root: Int32) throws {
        let data = try JSONEncoder().encode(Archive(version: 1, scope: name, notes: notes))
        guard data.count <= Self.fileLimit else { throw Failure.tooLarge }
        let tmp = ".via-note-\(UUID().uuidString)"
        let fd = openat(root, tmp, O_WRONLY | O_CLOEXEC | O_NOFOLLOW | O_CREAT | O_EXCL, 0o600 as mode_t)
        guard fd >= 0 else { throw Failure.unavailable }
        defer { close(fd); unlinkat(root, tmp, 0) }
        guard data.withUnsafeBytes({ Darwin.write(fd, $0.baseAddress, $0.count) }) == data.count,
              fsync(fd) == 0, renameat(root, tmp, root, name) == 0 else { throw Failure.unavailable }
    }
}
#endif
