import Foundation
import SQLite3

/// Standalone parser checks. See docs/Via/FILES.md for the swiftc command.
@main
enum ViaFilePreviewTests {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("via-preview-\(UUID().uuidString)", isDirectory: true)
        let input = dir.appendingPathComponent("docs", isDirectory: true)
        try fm.createDirectory(at: input, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        func assertScene(_ ext: String, _ bytes: Data, _ positions: Int, _ faces: Int) throws {
            let url = input.appendingPathComponent("model.\(ext)")
            try bytes.write(to: url)
            let document = try MiaDocument.inspect(url)
            guard let mesh = document.geometry else { fatalError("no geometry \(ext)") }
            precondition(mesh.vertices.count == positions && mesh.indices.count == faces * 3)
            precondition(mesh.vertices.allSatisfy { abs($0.x) <= 1 && abs($0.y) <= 1 && abs($0.z) <= 1 })
            let reread = try Data(contentsOf: url)
            precondition(reread == bytes)
            for n in [0, 8, 50, 84, bytes.count / 2, bytes.count - 4] where n < bytes.count {
                try bytes.prefix(n).write(to: url)
                _ = try? MiaDocument.inspect(url)
            }
            print("PASS \(ext) \(positions) vertices, \(faces) faces, truncated inputs")
        }
        func floats(_ numbers: [Float], big: Bool = false) -> Data {
            let bits = numbers.map { big ? $0.bitPattern.bigEndian : $0.bitPattern.littleEndian }
            return bits.withUnsafeBytes { Data($0) }
        }
        let triangle: [Float] = [0,0,0, 2,0,0, 0,1,0]
        let pcd = "FIELDS y x z\nSIZE 4 4 4\nTYPE F F F\nWIDTH 3\nHEIGHT 1\nPOINTS 3\nDATA "
        try assertScene("pcd", Data((pcd + "ascii\n0 0 0\n2 0 0\n0 1 0\n").utf8), 3, 0)
        try assertScene("pcd", Data((pcd + "binary\r\n").utf8) + floats(triangle), 3, 0)
        let block = Data([38,0,0,0,36,0,0,0,31]) + floats([0,2,0,0,0,1,0,0]) + Data([3,0,0,0,0])
        try assertScene("pcd", Data((pcd + "binary_compressed\n").utf8) + block, 3, 0)
        func ply(_ storage:String) -> Data {
            Data("ply\nformat \(storage) 1.0\nelement vertex 3\nproperty float x\nproperty float y\nproperty float z\nelement face 1\nproperty list uchar int vertex_indices\nend_header\n".utf8)
        }
        try assertScene("ply", ply("ascii") + Data("0 0 0\n2 0 0\n0 1 0\n3 0 1 2\n".utf8), 3, 1)
        for big in [true, false] {
            let faces = ([UInt32(0),1,2].map { big ? $0.bigEndian : $0.littleEndian }).withUnsafeBytes { Data($0) }
            try assertScene("ply", ply(big ? "binary_big_endian":"binary_little_endian") + floats(triangle, big:big) + Data([3]) + faces, 3, 1)
        }
        try assertScene("stl", Data(repeating:0, count:80) + Data([1,0,0,0]) + floats([0,0,1]+triangle) + Data([0,0]), 3, 1)
        let ascii = "solid test\nfacet normal 0 0 1\nouter loop\nvertex 0 0 0\nvertex 2 0 0\nvertex 0 1 0\nendloop\nendfacet\nendsolid test\n"
        try assertScene("stl", Data(ascii.utf8), 3, 1)
        let obj = "mtllib ./unused.mtl\nv 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nf -4/1 -3/2 -2/3 -1/4\n"
        try assertScene("obj", Data(obj.utf8), 4, 2)
        for (name, data) in [
            ("bad.ply", ply("ascii") + Data("0 0 0\n2 0 0\n0 1 0\n3 0 1 8".utf8)),
            ("huge.pcd", Data(pcd.replacingOccurrences(of:"POINTS 3",with:"POINTS 99999999999999999").utf8)),
            ("bad.pcd", Data((pcd+"binary_compressed\n").utf8) + Data([2,0,0,0,36,0,0,0,255,1])),
            ("nonfinite.stl", Data(ascii.replacingOccurrences(of:"vertex 0",with:"vertex NaN").utf8))
        ] {
            let file = input.appendingPathComponent(name)
            try data.write(to:file)
            let doc = try? MiaDocument.inspect(file)
            precondition(doc?.geometry == nil)
        }
        print("PASS malformed inputs rejected")
        for big in [false, true] {
            let file = input.appendingPathComponent("synthetic.elf")
            var elf = Data(repeating:0, count:big ? 52 : 64)
            elf[0...6] = Data([0x7f,69,76,70,big ? 1:2,big ? 2:1,1])
            elf[big ? 19 : 18] = big ? 40 : 183
            elf[big ? 27 : 24] = 64
            if !big { elf[28] = 1 }
            elf[big ? 45 : 56] = 3
            elf[big ? 49 : 60] = 7
            try elf.write(to:file)
            let info = try MiaDocument.inspect(file)
            precondition(info.kind == .summary && info.text.contains(big ? "ARM" : "AArch64"))
            precondition(info.text.contains(big ? "0x40" : "0x100000040"))
            precondition(info.text.contains("Program headers   3") && info.text.contains("Section headers   7"))
            let chinese = try MiaDocument.inspect(file, uiLanguage: "zh-Hans")
            precondition(chinese.text.contains("程序头   3") && chinese.text.contains("节头   7"))
        }
        print("PASS ELF32 big-endian and ELF64 little-endian header fields")
        for ext in ["csv", "tsv", "psv"] {
            let file = input.appendingPathComponent("table." + ext)
            try Data("\u{feff}a,b\n1,2".utf8).write(to:file)
            let doc = try MiaDocument.inspect(file)
            precondition(doc.kind == .sheet && doc.text == "a,b\n1,2" && doc.language == ext)
        }
        print("PASS local delimited table routing and UTF-8 BOM")
        for ext in ["html", "HTM", "shtml", "shtm"] {
            let file = input.appendingPathComponent("report." + ext)
            let markup = "<h1>本地报告</h1>"
            try Data(markup.utf8).write(to: file)
            let page = try MiaDocument.inspect(file)
            precondition(page.kind == .html && page.language == "html" && page.text == markup && page.canRunHTML)
            let hex = try MiaDocument.inspect(file, asBytes: true)
            precondition(hex.kind == .bytes && !hex.canRunHTML)
            try Data([0, 1, 2]).write(to: file)
            let binary = try MiaDocument.inspect(file)
            precondition(binary.kind == .bytes && !binary.canRunHTML)
        }
        let limit = 2 * 1024 * 1024
        let html = input.appendingPathComponent("boundary.html")
        for count in [0, limit - 1, limit, limit + 1] {
            try Data(repeating: 65, count: count).write(to: html)
            let doc = try MiaDocument.inspect(html)
            precondition(doc.canRunHTML == (count > 0 && count <= limit))
            precondition(doc.text.utf8.count == min(count, limit))
            if count > limit { precondition(doc.kind == .html && doc.note.contains("2 MiB")) }
        }
        let plain = input.appendingPathComponent("example.txt")
        try Data("<script>1</script>".utf8).write(to: plain)
        let code = try MiaDocument.inspect(plain)
        precondition(code.kind == .code && !code.canRunHTML)
        precondition(!MiaDocument(.html, "<script>1</script>").canRunHTML)
        print("PASS complete HTML only, 2 MiB boundary, empty, binary, HEX and plain text")
        let outside = dir.appendingPathComponent("secret.md")
        let inside = input.appendingPathComponent("本地 笔记.md")
        try Data().write(to:outside)
        try Data().write(to:inside)
        try fm.createSymbolicLink(at:input.appendingPathComponent("indirect.md"),withDestinationURL:outside)
        precondition(ViaDocumentLink.resolve("./本地 笔记.md",under:input)?.lastPathComponent == inside.lastPathComponent)
        for path in ["../secret.md", "indirect.md", "/etc/hosts", "//host/file", "file://host/file", "https://example.org", "foo\\bar", ".", "", "folder/../本地 笔记.md"] {
            precondition(ViaDocumentLink.resolve(path,under:input) == nil)
        }
        print("PASS relative document link boundaries")
        let dbFile = dir.appendingPathComponent("synthetic.db3")
        var db: OpaquePointer?
        precondition(sqlite3_open(dbFile.path,&db) == SQLITE_OK)
        let sql = """
        CREATE TABLE topics(id INTEGER PRIMARY KEY,name TEXT,type TEXT,serialization_format TEXT);
        CREATE TABLE messages(topic_id INTEGER,timestamp INTEGER);
        INSERT INTO topics VALUES (1,'/scan','sensor_msgs/msg/LaserScan','cdr');
        INSERT INTO messages VALUES (1,1000000000),(1,1100000000),(1,1200000000);
        """
        precondition(sqlite3_exec(db,sql,nil,nil,nil) == SQLITE_OK)
        precondition(sqlite3_close(db) == SQLITE_OK)
        let before = try Data(contentsOf:dbFile)
        let summary = try MiaDocument.inspect(dbFile)
        let after = try Data(contentsOf:dbFile)
        precondition(summary.text.contains("10.00 Hz") && summary.text.contains("/scan") && summary.text.contains("3 messages") && before == after)
        print("PASS ROS 2 DB3 frequency estimate and input unchanged")
        if CommandLine.arguments.count > 1 {
            let demo = URL(fileURLWithPath: CommandLine.arguments[1],isDirectory:true)
            for name in ["室内扫描.pcd", "巡检小车.ply"] {
                let doc = try MiaDocument.inspect(demo.appendingPathComponent(name))
                guard let mesh = doc.geometry else { fatalError("demo not loaded") }
                if mesh.isCloud { precondition(mesh.vertices.count > 10_000) }
                else { precondition(mesh.vertices.count == 208 && mesh.indices.count == 376*3) }
                print("PASS \(name) \(mesh.vertices.count) vertices, \(mesh.indices.count/3) triangles")
            }
        }
    }
}
