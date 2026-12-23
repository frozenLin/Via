#if os(macOS)
import CraCore
import Darwin
import Foundation
import Testing

struct ViaNotesTests {
    private typealias Book = ViaNotebook
    private let fm = FileManager.default
    private let space = UUID()

    private func scope(_ profile: UUID? = nil, space: UUID? = nil) throws -> Book.Scope {
        try #require(Book.Scope(profile: profile, space: space ?? self.space, active: true,
                                standaloneWindow: false, standaloneSpace: false))
    }

    private func fixture(_ body: (URL, Book) throws -> Void) throws {
        let root = DataFolderPath.resolved(fm.temporaryDirectory).appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: root) }
        let book = Book(root: root, scope: try scope())
        #expect(try book.flush().isEmpty)
        #expect(try fm.contentsOfDirectory(atPath: root.path).isEmpty)
        try body(root, book)
    }

    @Test func requiresAnActiveNormalWindowAndNormalSpace() throws {
        for active in [true, false] {
            for privateWindow in [true, false] {
                for privateSpace in [true, false] {
                    let access = Book.Scope(profile: nil, space: space, active: active,
                                            standaloneWindow: privateWindow, standaloneSpace: privateSpace)
                    #expect((access != nil) == (active && !privateWindow && !privateSpace))
                }
            }
        }
        let allowed = ViaAgentPolicy.Access(history: true, bookmarks: true)
        for op in ["notes", "readNote", "writeNote", "searchNotes"] {
            let input = try JSONSerialization.data(withJSONObject: ["op": op])
            #expect(ViaAgentPolicy.decode(input, access: allowed) == nil)
        }
    }

    @Test func reopenSearchEraseAndIsolate() throws {
        try fixture { root, book in
            let split = UUID()
            _ = try book.flush(.init(id: nil, markdown: "# 设计\n空间"))
            _ = try book.flush(.init(id: split, markdown: "# 工具\nCafé\n构建"))
            let reopened = Book(root: root, scope: try scope())
            let notes = try reopened.flush()
            #expect(Book.rows(notes, currentSplit: split, query: "").map(\.id) == [split, nil])
            #expect(Book.rows(notes, currentSplit: nil, query: "").map(\.title) == ["设计", "工具"])
            #expect(Book.rows(notes, currentSplit: nil, query: " CAFÉ ").first?.id == split)
            #expect(Book.rows(notes, currentSplit: nil, query: "构建").first?.id == split)
            #expect(Book.rows(notes, currentSplit: UUID(), query: "none").isEmpty)
            #expect(try Book(root: root, scope: scope(UUID())).flush().isEmpty)
            #expect(try Book(root: root, scope: scope(space: UUID())).flush().isEmpty)
            _ = try reopened.flush(.init(id: split, markdown: ""))
            #expect(try book.flush().map(\.title) == ["设计"])
        }
    }

    @Test func savesInOrderAndRefusesStaleEdits() throws {
        try fixture { root, book in
            let second = Book(root: root, scope: try scope())
            _ = try second.flush()
            let split = UUID()
            book.update(.init(id: split, markdown: "draft")) { _ in }
            _ = try book.flush(.init(id: split, markdown: "final"))
            #expect(throws: Book.Failure.conflict) { try second.flush(.init(id: split, markdown: "stale")) }
            let merged = try second.flush(.init(id: nil, markdown: "space"))
            #expect(Set(merged.map(\.markdown)) == ["final", "space"])
            let huge = String(repeating: "字", count: Book.noteLimit / 3 + 1)
            #expect(throws: Book.Failure.tooLarge) { try second.flush(.init(id: nil, markdown: huge)) }
            #expect(try second.flush() == merged)
        }
    }

    @Test func rejectsUnsafeOrForeignFilesWithoutReplacingThem() throws {
        try fixture { root, book in
            _ = try book.flush(.init(id: nil, markdown: "first"))
            let file = try #require(fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil).first)
            let bytes = try Data(contentsOf: file)
            let other = root.appendingPathComponent("other")
            #expect(chmod(file.path, 0o644) == 0)
            #expect(throws: Book.Failure.unavailable) { try book.flush() }
            #expect(chmod(file.path, 0o600) == 0)
            try fm.linkItem(at: file, to: other)
            #expect(throws: Book.Failure.unavailable) { try book.flush() }
            try fm.removeItem(at: file)
            try fm.createSymbolicLink(at: file, withDestinationURL: other)
            #expect(throws: Book.Failure.unavailable) { try book.flush(.init(id: nil, markdown: "unsafe")) }
            #expect(try Data(contentsOf: other) == bytes)
            try fm.removeItem(at: file)
            try fm.moveItem(at: other, to: file)
            var json = try #require(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
            json["scope"] = "foreign"
            for invalid in [try JSONSerialization.data(withJSONObject: json), Data("{".utf8)] {
                try invalid.write(to: file)
                #expect(throws: Book.Failure.unavailable) { try book.flush(.init(id: nil, markdown: "overwrite")) }
                #expect(try Data(contentsOf: file) == invalid)
            }
        }
    }

    @Test func markdownHasNoActionableURLs() {
        let source = """
        # Heading **bold**
        - [label](https://example.invalid)
        - ![image](file:///example)

        ```swift
        let n = 1
        ```
        > text
        """
        let blocks = Book.preview(source)
        #expect(blocks.map(\.kind) == [.heading(1), .text, .text, .code, .quote])
        #expect(blocks.map { String($0.text.characters) }.prefix(3) == ["Heading bold", "• label", "• image"])
        #expect(blocks.allSatisfy { $0.text.runs.allSatisfy { $0.link == nil && $0.imageURL == nil } })
    }
}
#endif
