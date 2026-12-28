import Foundation
import UniformTypeIdentifiers

/// Inspect only regular local files. Reading the front of an unknown file never invokes its default application.
struct MiaDocument {
    enum Kind: Equatable { case pdf, system, media, markdown, html, code, sheet, summary, bytes, raster(Int, Int, Data) }
    let kind: Kind
    let text: String
    let language: String
    let note: String
    private(set) var canRunHTML = false
    var geometry: ViaGeometry?

    init(_ kind: Kind, _ text: String = "", language: String = "", note: String = "") {
        self.kind = kind
        self.text = text
        self.language = language
        self.note = note
    }

    static let htmlExtensions: Set<String> = ["html", "htm", "shtml", "shtm"]
    static let markdown = Set(["md", "mdown", "mkd", "markdown", "mdx", "mdwn", "rmd", "qmd"])
    static let office = Set("doc docx docm dot dotx ppt pptx pptm pps ppsx xls xlsx xlsm xlsb xlt xltx odt ods odp pages key numbers rtf rtfd epub ai psd sketch usdz dng heic".split(separator: " ").map(String.init))
    static let media = Set("mkv webm ogv ogg wav flac mp4 m4v mpg mpeg mov avi mts ts m2ts m4a mp3 opus aac caf aiff wmv wma flv vob 3gp".split(separator: " ").map(String.init))
    static let aliases = [
        "h":"cpp","hpp":"cpp","hxx":"cpp","cc":"cpp","cxx":"cpp","cu":"cpp","ino":"cpp","c":"c",
        "xacro":"xml","urdf":"xml","srdf":"xml","sdf":"xml","launch":"xml","world":"xml","svg":"xml",
        "dae":"xml","rviz":"yaml","yml":"yaml","repos":"yaml","rosinstall":"yaml","params":"yaml",
        "msg":"yaml","srv":"yaml","action":"yaml","idl":"cpp","py":"python","sh":"bash","bashrc":"bash",
        "zsh":"bash","service":"ini","timer":"ini","conf":"ini","cmake":"cmake","toml":"ini","js":"javascript"
    ]

    static func inspect(_ url: URL, asBytes: Bool = false, uiLanguage: String = "en") throws -> Self {
        let zh = uiLanguage.hasPrefix("zh")
        let attrs = try url.resourceValues(forKeys: [.isRegularFileKey,.fileSizeKey,.contentTypeKey])
        guard attrs.isRegularFile == true else { throw CocoaError(.fileReadUnsupportedScheme) }
        let ext = url.pathExtension.lowercased()
        if !asBytes {
            if ext == "pdf" { return Self(.pdf) }
            if office.contains(ext) { return Self(.system) }
            if let summary = try MiaDeveloperFile.summary(for: url, zh: zh) {
                var doc = Self(.summary, summary)
                if ["pcd","ply","stl"].contains(ext) { doc.geometry = try? ViaGeometry(file:url) }
                return doc
            }
            if let local = try supplement(url, zh: zh) { return local }
            if media.contains(ext) && ext != "ts" || attrs.contentType?.conforms(to: .audio) == true ||
                (attrs.contentType?.conforms(to: .movie) == true && ext != "ts") { return Self(.media) }
            if attrs.contentType?.conforms(to: .image) == true && ext != "svg" { return Self(.system) }
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let limit = asBytes ? 8192 : 2 * 1024 * 1024
        let data = try file.read(upToCount: limit) ?? Data()
        let html = !asBytes && htmlExtensions.contains(ext)
        // The URL can cache an earlier size across reloads. Check EOF on the file we actually read.
        let length = html ? Int(clamping: try file.seekToEnd()) : attrs.fileSize ?? data.count
        let size = Int64(length).formatted(.byteCount(style: .file).locale(Locale(identifier: uiLanguage)))
        if data.isEmpty { return Self(.code, "", note: zh ? "空文件" : "Empty file") }
        if !asBytes {
            let text: String?
            if data.starts(with: [0xff,0xfe]) || data.starts(with: [0xfe,0xff]) {
                text = String(data: data, encoding: .utf16)
            } else if data.contains(0) {
                text = nil
            } else {
                let utf8 = data.starts(with: [239,187,191]) ? data.dropFirst(3) : data[...]
                text = String(data: utf8, encoding: .utf8) ?? (length > limit ? String(decoding: utf8, as: UTF8.self) : nil)
            }
            if let text {
                let note = length > limit ? (zh ? "只显示前 2 MiB，共 \(size)" : "First 2 MiB of \(size)") : size
                if html {
                    var doc = Self(.html, text, language: "html", note: note)
                    doc.canRunHTML = data.count == length
                    return doc
                }
                let lang = aliases[ext] ?? (url.lastPathComponent == "CMakeLists.txt" ? "cmake" : ext)
                let kind: Kind = markdown.contains(ext) ? .markdown : ["csv","tsv","psv"].contains(ext) ? .sheet : .code
                var doc = Self(kind, text, language: lang, note: note)
                if ext == "obj" { doc.geometry = try? ViaGeometry(file:url) }
                return doc
            }
            if ext == "ts" { return Self(.media) }
        }
        let slice = data.prefix(8192)
        var lines = [String]()
        for index in stride(from: 0, to: slice.count, by: 16) {
            let row = slice[index..<min(index+16,slice.count)]
            let hex = row.map { String(format:"%02X",$0) }.joined(separator: " ")
            let ascii = String(decoding: row.map { (32...126).contains($0) ? $0 : 46 }, as: UTF8.self)
            lines.append(String(format:"%08X   ",index) + hex.padding(toLength: 50, withPad:" ", startingAt:0) + ascii)
        }
        return Self(.bytes, lines.joined(separator: "\n"), note: zh ? "显示 \(slice.count) 字节，共 \(size)" : "Showing \(slice.count) bytes of \(size)")
    }
}
