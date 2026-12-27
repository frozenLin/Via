import Foundation

extension MiaDocument {
    private static let invalid = CocoaError(.fileReadCorruptFile)
    private static let archiveTypes: Set<String> = ["zip","jar","tar","tgz","tbz","tbz2","txz","taz","7z","rar","cpio","ar","deb","rpm","apk","whl","npz"]

    static func supplement(_ file: URL, zh: Bool) throws -> MiaDocument? {
        let ext = file.pathExtension.lowercased()
        if ext == "pgm" { return try map(file) }
        guard archiveTypes.contains(ext) || file.deletingPathExtension().pathExtension.lowercased() == "tar" else { return nil }
        // System bsdtar lists names only. The untrusted filename is never a command argument.
        let input = try FileHandle(forReadingFrom:file)
        defer { try? input.close() }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/tar")
        process.environment = ["LC_ALL":"en_US.UTF-8","PATH":"/usr/bin:/bin"]
        process.arguments = ["-tf","-"]
        process.standardInput = input
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        let reader = pipe.fileHandleForReading
        try process.run()
        defer {
            try? reader.close()
            if process.isRunning { process.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline:.now()+5) { [weak process] in
            if let process, process.isRunning { process.terminate() }
        }
        let maxBytes = 128 * 1024
        var listing = Data()
        while listing.count < maxBytes, let chunk = try reader.read(upToCount:8192), !chunk.isEmpty {
            listing.append(chunk)
        }
        let clipped = listing.count >= maxBytes
        if !clipped {
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { throw Self.invalid }
        }
        let names = String(decoding:listing.prefix(maxBytes), as:UTF8.self)
        let count = names.utf8.filter { $0 == 10 }.count
        let info = clipped ? (zh ? "目录仅显示前 128 KiB" : "First 128 KiB of the file list")
            : (zh ? "目录共 \(count) 项" : count == 1 ? "1 item" : "\(count) items")
        return Self(.summary, names, note: info + (zh ? " · 未解包" : " · Not extracted"))
    }

    /// Netpbm grayscale maps exported by ROS map_server, both ASCII P2 and big-endian binary P5.
    private static func map(_ url:URL) throws -> MiaDocument {
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size <= 64 * 1024 * 1024 else { throw CocoaError(.fileReadTooLarge) }
        try handle.seek(toOffset:0)
        let data = try handle.read(upToCount:Int(size)) ?? Data()
        var cursor = 0
        func space(_ v:UInt8) -> Bool { v == 32 || (9...13).contains(v) }
        func token() throws -> Data.SubSequence {
            while cursor < data.count {
                if data[cursor] == 35 {
                    while cursor < data.count && data[cursor] != 10 && data[cursor] != 13 { cursor += 1 }
                } else if space(data[cursor]) { cursor += 1 }
                else { break }
            }
            let start = cursor
            while cursor < data.count && !space(data[cursor]) && data[cursor] != 35 { cursor += 1 }
            guard (1...10).contains(cursor-start) else { throw Self.invalid }
            return data[start..<cursor]
        }
        func number() throws -> Int {
            var n = 0
            for c in try token() {
                guard (48...57).contains(c) else { throw Self.invalid }
                n = 10*n+Int(c)-48
            }
            return n
        }
        let magic = String(decoding:try token(),as:UTF8.self)
        let w = try number(), h = try number(), maximum = try number()
        guard ["P2","P5"].contains(magic), (1...32768).contains(w), (1...32768).contains(h), w*h <= 16_777_216,
              (1...65535).contains(maximum), cursor < data.count, space(data[cursor]) else { throw Self.invalid }
        cursor += 1
        let stride = maximum > 255 ? 2 : 1
        if magic == "P5" {
            if data.count-cursor == w*h*stride+1 && data[cursor-1] == 13 && data[cursor] == 10 { cursor += 1 }
            guard data.count-cursor >= w*h*stride else { throw Self.invalid }
        }
        var pixels = Data()
        if magic == "P5" && maximum == 255 {
            pixels = data.subdata(in:cursor..<(cursor+w*h))
        } else {
            pixels.reserveCapacity(w*h)
            for _ in 0..<(w*h) {
                let level:Int
                if magic == "P2" { level = try number() }
                else {
                    level = stride == 1 ? Int(data[cursor]) : Int(data[cursor])*256+Int(data[cursor+1])
                    cursor += stride
                }
                guard level <= maximum else { throw Self.invalid }
                pixels.append(UInt8(level*255/maximum))
            }
        }
        return Self(.raster(w,h,pixels),note:"PGM \(magic) · \(w) × \(h)")
    }
}
