import Foundation
import Darwin
import SQLite3

/// File metadata only. Never invokes the file, imports ROS plugins or expands compressed data.
enum MiaDeveloperFile {
    static func summary(for url: URL, zh: Bool) throws -> String? {
        guard url.isFileURL, [nil, "", "localhost"].contains(url.host),
              !url.absoluteString.lowercased().contains("%00") else { throw CocoaError(.fileReadUnsupportedScheme) }
        let file = try Source(url)
        let prefix = try file.read(0, 84)
        if prefix.starts(with: [0x7f, 69, 76, 70]) { return try elf(prefix, zh: zh) }
        switch url.pathExtension.lowercased() {
        case "db3" where prefix.starts(with: "SQLite format 3\0".utf8):
            return try database(file, zh: zh)
        case "mcap" where prefix.starts(with: magic):
            return try mcap(file, zh: zh)
        case "bag" where prefix.starts(with: "#ROSBAG V2.0\n".utf8):
            return try bag(file, zh: zh)
        case "stl" where prefix.count == 84:
            let count = try prefix.number(80, 4)
            guard file.size == 84 + count * 50 else { return try geometry(file, format: "stl", zh: zh) }
            return zh ? "STL · 二进制\n\(count) 个三角形\n每个三角形记录 50 字节"
                : "STL · Binary\nTriangles   \(count)\n50 bytes per triangle"
        case "pcd", "ply", "stl":
            return try geometry(file, format: url.pathExtension.lowercased(), zh: zh)
        default:
            return nil
        }
    }

    private static let damaged = CocoaError(.fileReadCorruptFile)
    private static let magic = Data([0x89, 0x4d, 0x43, 0x41, 0x50, 0x30, 0x0d, 0x0a])

    final class Source {
        let handle: FileHandle
        let size: UInt64

        init(_ url: URL) throws {
            let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            var info = stat()
            var volume = statfs()
            guard fstat(fd, &info) == 0, info.st_size >= 0, (info.st_mode & S_IFMT) == S_IFREG,
                  fstatfs(fd, &volume) == 0, (volume.f_flags & UInt32(MNT_LOCAL)) != 0 else {
                throw CocoaError(.fileReadNoPermission)
            }
            size = UInt64(info.st_size)
        }

        func read(_ offset: UInt64, _ count: Int) throws -> Data {
            guard offset <= size, count >= 0, count <= 65536 else { throw damaged }
            let n = min(Int(size - offset), count)
            if n == 0 { return Data() }
            try handle.seek(toOffset: offset)
            guard let bytes = try handle.read(upToCount: n), bytes.count == n else { throw damaged }
            return bytes
        }
    }

    private static func elf(_ d: Data, zh: Bool) throws -> String {
        guard d.count >= 52, [1, 2].contains(d[4]), [1, 2].contains(d[5]), d[6] == 1,
              d[4] == 1 || d.count >= 64 else { throw damaged }
        let big = d[5] == 2
        let is64 = d[4] == 2
        let cpu = try d.number(18, 2, big: big)
        let kind = try d.number(16, 2, big: big)
        let entry = try d.number(24, is64 ? 8 : 4, big: big)
        let programs = try d.number(is64 ? 56 : 44, 2, big: big)
        let sections = try d.number(is64 ? 60 : 48, 2, big: big)
        let sectionOffset = try d.number(is64 ? 40 : 32, is64 ? 8 : 4, big: big)
        let arches: [UInt64: String] = [3: "x86", 8: "MIPS", 20: "PowerPC", 21: "PowerPC64", 40: "ARM",
                                      62: "x86_64", 183: "AArch64", 243: "RISC-V", 247: "BPF", 258: "LoongArch"]
        let kinds: [UInt64: String] = zh
            ? [1: "可重定位目标", 2: "可执行文件", 3: "共享对象或 PIE", 4: "核心转储"]
            : [1: "Relocatable", 2: "Executable", 3: "Shared object or PIE", 4: "Core dump"]
        let endian = zh ? (big ? "大端" : "小端") : (big ? "Big-endian" : "Little-endian")
        let unknown = zh ? "未知" : "Unknown", extended = zh ? "扩展计数" : "Extended count"
        return """
        ELF · \(is64 ? 64 : 32)\(zh ? " 位" : "-bit") · \(endian)
        \(zh ? "架构" : "Architecture")   \(arches[cpu] ?? unknown)  (\(cpu))
        \(zh ? "类型" : "Type")   \(kinds[kind] ?? unknown)  (\(kind))
        \(zh ? "入口" : "Entry point")   0x\(String(entry, radix: 16))
        \(zh ? "程序头" : "Program headers")   \(programs == 0xffff ? extended : String(programs))
        \(zh ? "节头" : "Section headers")   \(sections == 0 && sectionOffset != 0 ? extended : String(sections))
        """
    }

    private static func geometry(_ file: Source, format: String, zh: Bool) throws -> String? {
        let bytes = try file.read(0, 65536)
        let lines = bytes.split(separator: 10, maxSplits: 256).prefix(256)
        let rows = lines.map {
            String(decoding: $0.prefix(320), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).singleLine
        }
        switch format {
        case "pcd":
            guard rows.contains(where: { $0.hasPrefix("FIELDS ") || $0.hasPrefix("COLUMNS ") }),
                  let end = rows.firstIndex(where: { $0.hasPrefix("DATA ") }) else { return nil }
            var result = [zh ? "PCD · 点云" : "PCD · Point cloud"] + rows.prefix(end + 1)
            if rows[end].lowercased() == "data ascii" {
                result += rows.dropFirst(end + 1).prefix(10)
            } else if rows[end].lowercased() == "data binary" {
                result += try pointSample(bytes, start: lines[end].endIndex + 1, header: rows.prefix(end), zh: zh)
            }
            return result.joined(separator: "\n")
        case "ply":
            guard rows.first == "ply", let end = rows.firstIndex(of: "end_header") else { return nil }
            let samples = rows.contains { $0.hasPrefix("format ascii ") } ? 10 : 0
            return ([zh ? "PLY · 几何数据" : "PLY · Geometry"] + rows.prefix(end + 1 + samples)).joined(separator: "\n")
        default:
            guard rows.first?.hasPrefix("solid") == true, rows.contains(where: { $0.hasPrefix("facet ") }) else { return nil }
            return (["STL · ASCII"] + rows.prefix(24)).joined(separator: "\n")
        }
    }

    /// Interleaved PCD fields from little-endian hosts. For compressed payloads show only the header.
    private static func pointSample(_ bytes: Data, start: Int, header: ArraySlice<String>, zh: Bool) throws -> [String] {
        func values(_ name: String) -> [Substring] {
            guard let line = header.first(where: { $0.hasPrefix(name + " ") }) else { return [] }
            return Array(line.split(separator: " ").dropFirst())
        }
        let types = values("TYPE"), sizes = values("SIZE"), counts = values("COUNT")
        guard !types.isEmpty, types.count == sizes.count, counts.isEmpty || counts.count == types.count,
              let points = Int(values("POINTS").first ?? ""), points > 0 else { return [] }
        var fields: [(Substring, Int)] = []
        for i in types.indices {
            guard let size = Int(sizes[i]), [1, 2, 4, 8].contains(size),
                  let n = Int(counts.isEmpty ? "1" : counts[i]), n > 0, n <= 32 - fields.count else { return [] }
            fields += Array(repeating: (types[i], size), count: n)
        }
        var i = start
        var sample = ["", zh ? "点样本 · 按小端读取" : "Point sample · Little-endian"]
        let width = fields.reduce(0) { $0 + $1.1 }
        for _ in 0..<min(10, points) where i + width <= bytes.count {
            var row: [String] = []
            for (kind, size) in fields {
                let bits = try bytes.number(i, size)
                switch kind {
                case "F" where size == 4: row.append(String(Float(bitPattern: UInt32(bits))))
                case "F" where size == 8: row.append(String(Double(bitPattern: bits)))
                case "U": row.append(String(bits))
                case "I":
                    let shift = 64 - size * 8
                    row.append(String(Int64(bitPattern: bits << shift) >> shift))
                default: return []
                }
                i += size
            }
            sample.append(row.joined(separator: " "))
        }
        return sample.count > 2 ? sample : []
    }

    /// Query the closed bag as immutable. Never evaluate statements read from the selected file.
    private static func database(_ file: Source, zh: Bool) throws -> String {
        // Resolve the already-open file through its descriptor. Foundation rewrites /private/var
        // as /var, a symlink which correctly trips SQLite's NOFOLLOW.
        var path = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        guard fcntl(file.handle.fileDescriptor, F_GETPATH, &path) == 0,
              let resolved = String(validatingUTF8: path) else { throw damaged }
        let location = URL(fileURLWithPath: resolved)
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW | SQLITE_OPEN_PRIVATECACHE
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(location.absoluteString + "?immutable=1", &db, flags, nil) == SQLITE_OK, let db,
              sqlite3_db_readonly(db, "main") == 1 else { throw damaged }
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 1 << 20)
        sqlite3_limit(db, SQLITE_LIMIT_COLUMN, 128)
        sqlite3_limit(db, SQLITE_LIMIT_EXPR_DEPTH, 24)
        sqlite3_limit(db, SQLITE_LIMIT_ATTACHED, 0)
        guard sqlite3_exec(db, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON; PRAGMA cache_size=-1024;", nil, nil, nil) == SQLITE_OK,
              sqlite3_set_authorizer(db, { _, op, name, _, schema, source in
                  guard source == nil else { return SQLITE_DENY }
                  if op == SQLITE_SELECT { return SQLITE_OK }
                  guard op == SQLITE_READ, let name, let schema, String(cString: schema) == "main",
                        ["topics", "messages"].contains(String(cString: name)) else { return SQLITE_DENY }
                  return SQLITE_OK
              }, nil) == SQLITE_OK else { throw damaged }
        let deadline = DispatchTime.now().uptimeNanoseconds + 300_000_000
        return try withUnsafePointer(to: deadline) { pointer in
            sqlite3_progress_handler(db, 1000, { ptr in
                guard let ptr else { return 1 }
                return DispatchTime.now().uptimeNanoseconds > ptr.load(as: UInt64.self) ? 1 : 0
            }, UnsafeMutableRawPointer(mutating: pointer))
            defer { sqlite3_progress_handler(db, 0, nil, nil) }
            func query(_ sql: String, row: (OpaquePointer) -> Void) throws {
                var statement: OpaquePointer?
                defer { sqlite3_finalize(statement) }
                guard sqlite3_prepare_v3(db, sql, -1, UInt32(SQLITE_PREPARE_NO_VTAB), &statement, nil) == SQLITE_OK,
                      let statement, sqlite3_stmt_readonly(statement) == 1 else { throw damaged }
                var status = sqlite3_step(statement)
                while status == SQLITE_ROW { row(statement); status = sqlite3_step(statement) }
                guard status == SQLITE_DONE else { throw damaged }
            }
            var topics: [(Int64, String)] = []
            do {
                try query("SELECT id,name,type,serialization_format FROM main.topics NOT INDEXED LIMIT 65") { s in
                    func text(_ col: Int32) -> String {
                        guard let value = sqlite3_column_text(s, col) else { return "?" }
                        let length = min(192, Int(sqlite3_column_bytes(s, col)))
                        return String(decoding: UnsafeBufferPointer(start: value, count: length), as: UTF8.self).singleLine
                    }
                    topics.append((sqlite3_column_int64(s, 0), "\(text(1))  ·  \(text(2))  ·  \(text(3))"))
                }
            } catch { return zh ? "SQLite · DB3\n无法安全读取 ROS 2 话题表。" : "SQLite · DB3\nCouldn’t safely read the ROS 2 topic table." }
            var count = 0
            var first: Int64 = .max, last: Int64 = .min
            struct Timing {
                var count = 0
                var start: Int64 = .max
                var end: Int64 = .min
                mutating func record(_ timestamp: Int64) {
                    count += 1
                    start = min(start,timestamp)
                    end = max(end,timestamp)
                }
                func frequency(zh: Bool) -> String {
                    let seconds = (Double(end) - Double(start)) / 1e9
                    guard count > 1, seconds > 0 else { return "" }
                    return String(format: zh ? "  ·  约 %.2f Hz" : "  ·  ≈ %.2f Hz", Double(count-1)/seconds)
                }
            }
            var messages: [Int64: Timing] = [:]
            try query("SELECT topic_id,timestamp FROM main.messages NOT INDEXED LIMIT 4097") { s in
                if count < 4096 {
                    let stamp = sqlite3_column_int64(s, 1)
                    messages[sqlite3_column_int64(s, 0), default: Timing()].record(stamp)
                    first = min(first, stamp)
                    last = max(last, stamp)
                }
                count += 1
            }
            let scope = count > 4096 ? (zh ? "前 4096 条消息抽样" : "Sample of first 4,096 messages") : messagesLabel(count, zh: zh)
            let limit = topics.count > 64 ? (zh ? " · 仅列前 64 个话题" : " · First 64 topics") : ""
            let scopeNote = zh ? "仅主文件，不含未合并的 WAL" : "Main file only, excluding unmerged WAL"
            let span = count == 0 ? "" : String(format: " · %.3f s", (Double(last) - Double(first)) / 1e9)
            let rows = topics.prefix(64).map { id, topic -> String in
                let t = messages[id] ?? Timing()
                return "\(topic)  ·  \(messagesLabel(t.count, zh: zh))\(t.frequency(zh: zh))"
            }
            return (["ROS 2 · rosbag2 · SQLite\n\(scope)\(span)\(limit) · \(scopeNote)\n"] + rows).joined(separator: "\n")
        }
    }

    private static func messagesLabel(_ count: some BinaryInteger, zh: Bool) -> String {
        zh ? "\(count) 条消息" : count == 1 ? "1 message" : "\(count) messages"
    }

    /// MCAP indexes can be reached at a known distance from EOF even in a multi-GB recording.
    private static func mcap(_ file: Source, zh: Bool) throws -> String {
        guard file.size >= 54 else { throw damaged }
        let end = file.size - 37
        let footer = try file.read(end, 37)
        guard footer.suffix(8) == magic, footer[0] == 2, try footer.number(1, 8) == 20 else { throw damaged }
        let index = try footer.number(9, 8)
        let initial = try file.read(8, 9)
        let length = try initial.number(1, 8)
        guard initial[0] == 1, length <= end - 17 else { throw damaged }
        let header = try file.read(17, Int(min(1024, length)))
        let profile = try header.shortString(0)
        let library = try header.shortString(profile.next)
        let first = 17 + length
        guard index == 0 || (index >= first && index < end) else { throw damaged }
        var offset = index > 0 ? index : first
        var schemas: [UInt64: String] = [:]
        var channels: [UInt64: (schema: UInt64, title: String)] = [:]
        var counts: [UInt64: UInt64] = [:]
        var total: UInt64?
        var stats: String?
        var chunks = false
        var statsMapped = false
        for _ in 0..<512 {
            if offset >= end { break }
            let record = try file.read(offset, 9)
            let size = try record.number(1, 8)
            guard end - offset >= 9, size <= end - offset - 9 else { throw damaged }
            offset += 9
            func body(_ limit: UInt64 = 1024) throws -> Data { try file.read(offset, Int(min(size, limit))) }
            switch record[0] {
            case 3: // schema
                let d = try body()
                schemas[try d.number(0, 2)] = try d.shortString(2).value
            case 4: // channel
                let d = try body()
                let name = try d.shortString(4)
                let encoding = try d.shortString(name.next)
                channels[try d.number(0, 2)] = (try d.number(2, 2), "\(name.value)  ·  \(encoding.value)")
            case 5 where index == 0:
                let channel = try body(2).number(0, 2)
                counts[channel, default: 0] += 1
            case 6:
                chunks = true
            case 11 where index > 0: // summary statistics, not payloads
                let d = try body(5166)
                let n = try d.number(0, 8)
                total = n
                let start = try d.number(26, 8)
                let stop = try d.number(34, 8)
                let span = stop >= start ? String(format: " · %.3f s", Double(stop - start) / 1e9) : ""
                let channelCount = try d.number(10, 4), chunkCount = try d.number(22, 4)
                let details = zh ? "\(channelCount) 个通道 · \(chunkCount) 个区块" : "Channels \(channelCount) · Chunks \(chunkCount)"
                stats = "\(messagesLabel(n, zh: zh)) · \(details)\(span)"
                let bytes = try d.number(42, 4)
                guard bytes % 10 == 0, bytes + 46 <= size else { throw damaged }
                statsMapped = bytes > 0
                for i in 0..<Int(min(bytes / 10, 512)) {
                    counts[try d.number(46 + i * 10, 2)] = try d.number(48 + i * 10, 8)
                }
            default:
                break
            }
            offset += size
        }
        let whole = offset == end && !chunks && index == 0
        var rows = ["MCAP · \(profile.value) · \(library.value)"]
        if let stats { rows.append(stats) }
        else if whole { rows.append(messagesLabel(counts.values.reduce(0, +), zh: zh)) }
        else { rows.append(zh ? "无可用统计，未展开消息区块。" : "Statistics unavailable. Message chunks were left compressed.") }
        if offset < end { rows.append(zh ? "已达 512 条记录的扫描上限。" : "Scan limited to 512 records.") }
        if channels.count > 64 { rows.append(zh ? "仅列前 64 个通道。" : "Showing the first 64 channels.") }
        if !channels.isEmpty { rows.append("") }
        for key in channels.keys.sorted().prefix(64) {
            guard let c = channels[key] else { continue }
            let schema = schemas[c.schema] ?? "schema \(c.schema)"
            let count = counts[key] ?? (whole || total == 0 ? 0 : nil)
            let suffix = (statsMapped || whole || total == 0) ? count.map { "  ·  \(messagesLabel($0, zh: zh))" } ?? "" : ""
            rows.append("\(c.title)  ·  \(schema)\(suffix)")
        }
        return rows.joined(separator: "\n")
    }

    /// A ROS 1 v2 bag stores connection headers after the data chunks.
    private static func bag(_ file: Source, zh: Bool) throws -> String {
        func fields(_ d: Data, through last: String? = nil) throws -> [String: Data] {
            var result: [String: Data] = [:]
            var start = 0
            while start < d.count {
                let length = try Int(d.number(start, 4))
                start += 4
                let end = start + length
                guard end <= d.count, let eq = d[start..<end].firstIndex(of: 61), eq > start else { throw damaged }
                let key = String(decoding: d[start..<eq], as: UTF8.self)
                result[key] = d.subdata(in: (eq + 1)..<end)
                if key == last { break }
                start = end
            }
            return result
        }
        func block(_ at: inout UInt64, limit: UInt64) throws -> Data {
            let n = try file.read(at, 4).number(0, 4)
            at += 4
            guard n <= file.size - at else { throw damaged }
            let bytes = try file.read(at, Int(min(n, limit)))
            at += n
            return bytes
        }
        var cursor: UInt64 = 13
        let header = try fields(block(&cursor, limit: 4096))
        guard header["op"]?.first == 3, let offset = try header["index_pos"]?.number(0, 8),
              let topics = try header["conn_count"]?.number(0, 4), let chunks = try header["chunk_count"]?.number(0, 4) else { throw damaged }
        var rows = ["ROS 1 · rosbag V2.0", zh ? "\(topics) 个连接 · \(chunks) 个区块" : "Connections \(topics) · Chunks \(chunks)"]
        if offset == 0 { return (rows + [zh ? "文件未建立索引。" : "File has no index."]).joined(separator: "\n") }
        guard offset >= cursor, offset <= file.size else { throw damaged }
        cursor = offset
        if topics > 64 { rows.append(zh ? "仅列前 64 个连接。" : "Showing the first 64 connections.") }
        for _ in 0..<min(64, topics) {
            let head = try fields(block(&cursor, limit: 2048))
            guard head["op"]?.first == 7, let topic = head["topic"] else { throw damaged }
            let d = try block(&cursor, limit: 8192)
            let type = try? fields(d, through: "type")["type"]
            rows.append("\(topic.label)  ·  \(type?.label ?? (zh ? "类型未知" : "Unknown type"))")
        }
        return rows.joined(separator: "\n")
    }
}

private extension Data {
    func number(_ position: Int, _ width: Int, big: Bool = false) throws -> UInt64 {
        guard position >= 0, position <= count - width else { throw CocoaError(.fileReadCorruptFile) }
        var result: UInt64 = 0
        for i in 0..<width {
            result = (result << 8) | UInt64(self[position + (big ? i : width - 1 - i)])
        }
        return result
    }

    func shortString(_ offset: Int) throws -> (value: String, next: Int) {
        let length = try Int(number(offset, 4))
        let end = offset + 4 + length
        guard end <= count else { throw CocoaError(.fileReadCorruptFile) }
        return (subdata(in: (offset + 4)..<end).label, end)
    }

    var label: String {
        String(decoding: prefix(192), as: UTF8.self).singleLine
    }
}

private extension String {
    var singleLine: String {
        components(separatedBy: .controlCharacters.union(.newlines)).joined(separator: " ")
    }
}
