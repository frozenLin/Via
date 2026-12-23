import Foundation
import simd

/// A bounded, read-only mesh. Indexed triangles or XYZ points, normalized for the renderer.
struct ViaGeometry {
    typealias Point = SIMD3<Float>
    let vertices: [Point]
    let indices: [UInt32]
    let extent: Point
    var isCloud: Bool { indices.isEmpty }
    private static let invalid = CocoaError(.fileReadCorruptFile)
    private static let maxBytes = 64 * 1024 * 1024
    private static let maxVertices = 300_000
    private static let maxFaces = 200_000

    init(file: URL) throws {
        let source = try MiaDeveloperFile.Source(file)
        guard source.size > 0, source.size <= Self.maxBytes, let data = try source.handle.read(upToCount:Int(source.size)),
              data.count == source.size else { throw Self.invalid }
        var reader = Reader(bytes:data)
        let points: [Point]
        switch file.pathExtension.lowercased() {
        case "pcd": points = try Self.pcd(&reader); indices = []
        case "ply": (points, indices) = try Self.ply(&reader)
        case "obj": (points, indices) = try Self.obj(data)
        case "stl":
            points = try Self.stl(&reader)
            indices = (0..<UInt32(points.count)).map { $0 }
        default: throw Self.invalid
        }
        guard let first = points.first else { throw Self.invalid }
        var low = first, high = first
        for point in points {
            guard point.x.isFinite, point.y.isFinite, point.z.isFinite else { throw Self.invalid }
            low = simd_min(low,point)
            high = simd_max(high,point)
        }
        let span = high-low
        guard span.max().isFinite else { throw Self.invalid }
        extent = span
        let scale = max(span.max(),Float.leastNormalMagnitude)
        vertices = points.map { (($0-low) - span*0.5) / scale * 2 }
    }

    private enum Scalar {
        case float(Int), signed(Int), unsigned(Int)
        init(_ type: String) throws {
            switch type {
            case "float","float32","F4": self = .float(4)
            case "double","float64","F8": self = .float(8)
            case "char","int8","I1": self = .signed(1)
            case "short","int16","I2": self = .signed(2)
            case "int","int32","I4": self = .signed(4)
            case "uchar","uint8","U1": self = .unsigned(1)
            case "ushort","uint16","U2": self = .unsigned(2)
            case "uint","uint32","U4": self = .unsigned(4)
            default: throw invalid
            }
        }
        var size: Int {
            switch self { case .float(let n), .signed(let n), .unsigned(let n): return n }
        }
    }

    private struct Reader {
        let bytes: Data
        var i = 0
        var ascii = false
        var big = false

        mutating func header(through end: String) throws -> [[String]] {
            var rows: [[String]] = []
            while i < bytes.count && i < 65536 && rows.count < 256 {
                guard let newline = bytes[i..<min(bytes.count,65536)].firstIndex(of:10) else { break }
                let row = String(decoding:bytes[i..<newline],as:UTF8.self).split(whereSeparator:\.isWhitespace).map(String.init)
                i = newline+1
                guard let key = row.first else { continue }
                rows.append(row)
                if key == end { return rows }
            }
            throw invalid
        }

        mutating func token() throws -> String {
            while i < bytes.count && bytes[i] <= 32 { i += 1 }
            let start = i
            while i < bytes.count && bytes[i] > 32 { i += 1 }
            guard (1...128).contains(i-start) else { throw invalid }
            return String(decoding:bytes[start..<i],as:UTF8.self)
        }

        mutating func scalar(_ type: Scalar) throws -> Float {
            if ascii {
                guard let value = Float(try token()) else { throw invalid }
                return value
            }
            let width = type.size
            guard i >= 0, i <= bytes.count-width else { throw invalid }
            var bits: UInt64 = 0
            for n in 0..<width {
                bits = (bits << 8) | UInt64(bytes[i+(big ? n : width-1-n)])
            }
            i += width
            switch type {
            case .float(4): return Float(bitPattern:UInt32(bits))
            case .float: return Float(Double(bitPattern:bits))
            case .signed:
                let shift = 64-width*8
                return Float(Int64(bitPattern:bits << shift) >> shift)
            case .unsigned: return Float(bits)
            }
        }

        mutating func integer(_ type: Scalar, below limit: Int) throws -> Int {
            let n = try scalar(type)
            guard n >= 0, n < Float(limit), n.rounded() == n else { throw invalid }
            return Int(n)
        }

        mutating func vector() throws -> Point {
            try Point(scalar(.float(4)), scalar(.float(4)), scalar(.float(4)))
        }
    }

    private static func stl(_ r: inout Reader) throws -> [Point] {
        var points: [Point] = []
        if r.bytes.count >= 84 {
            r.i = 80
            if let n = try? r.integer(.unsigned(4), below:maxVertices/3+1), 84+n*50 == r.bytes.count {
                points.reserveCapacity(n*3)
                for _ in 0..<n {
                    r.i += 12
                    for _ in 0..<3 { points.append(try r.vector()) }
                    r.i += 2
                }
                return points
            }
        }
        r.i = 0
        r.ascii = true
        guard try r.token() == "solid" else { throw invalid }
        while r.i < r.bytes.count {
            let word = try r.token()
            if word == "endsolid" { break }
            if word == "vertex" {
                guard points.count < maxVertices else { throw invalid }
                points.append(try r.vector())
            }
        }
        guard points.count.isMultiple(of:3) else { throw invalid }
        return points
    }

    private static func pcd(_ r: inout Reader) throws -> [Point] {
        var fields: [String:[String]] = [:]
        for row in try r.header(through:"DATA") { fields[row[0]] = Array(row.dropFirst()) }
        guard let names = fields["FIELDS"] ?? fields["COLUMNS"], names.count <= 64,
              let types = fields["TYPE"], let sizes = fields["SIZE"], names.count == types.count, types.count == sizes.count,
              let storage = fields["DATA"]?.first, ["ascii","binary","binary_compressed"].contains(storage) else { throw invalid }
        let counts = fields["COUNT"] ?? Array(repeating:"1", count:names.count)
        guard counts.count == names.count else { throw invalid }
        var layout: [(type:Scalar, offset:Int, count:Int, axis:Int?)] = []
        var width = 0, values = 0
        for i in names.indices {
            guard let count = Int(counts[i]), (1...64).contains(count) else { throw invalid }
            let type = try Scalar(types[i]+sizes[i])
            layout.append((type, width, count, ["x","y","z"].firstIndex(of:names[i])))
            width += count * type.size
            values += count
        }
        guard Set(layout.compactMap(\.axis)).count == 3, values <= 128 else { throw invalid }
        let count: Int
        if let raw = fields["POINTS"]?.first, let n = Int(raw) { count = n }
        else {
            guard let w = Int(fields["WIDTH"]?.first ?? ""), let h = Int(fields["HEIGHT"]?.first ?? "1"),
                  (1...maxBytes).contains(w), (1...maxBytes).contains(h) else { throw invalid }
            count = w*h
        }
        let planar = storage == "binary_compressed"
        r.ascii = storage == "ascii"
        guard count > 0, count <= maxBytes/width, !r.ascii || count <= maxVertices else { throw invalid }
        if planar { r = Reader(bytes:try unpack(&r, expected:count*width)) }
        let start = r.i
        guard r.ascii || count*width <= r.bytes.count-start else { throw invalid }
        var points: [Point] = []
        points.reserveCapacity(min(maxVertices,count))
        let axes = layout.filter { $0.axis != nil }
        for row in stride(from:0, to:count, by:(count+maxVertices-1)/maxVertices) {
            var p = Point.zero
            if r.ascii {
                for field in layout {
                    for j in 0..<field.count {
                        let n = try r.scalar(field.type)
                        if let axis = field.axis, j == 0 { p[axis] = n }
                    }
                }
            } else {
                for field in axes {
                    guard let axis = field.axis else { continue }
                    r.i = start + (planar ? field.offset*count + row*field.count*field.type.size : row*width + field.offset)
                    p[axis] = try r.scalar(field.type)
                }
            }
            if p.x.isFinite && p.y.isFinite && p.z.isFinite { points.append(p) }
        }
        return points
    }

    /// PCL stores LZF-compressed PCD columns with two little-endian sizes.
    private static func unpack(_ r: inout Reader, expected: Int) throws -> Data {
        guard r.i <= r.bytes.count-8 else { throw invalid }
        let compressed = Int(r.bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:r.i,as:UInt32.self).littleEndian })
        let original = Int(r.bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:r.i+4,as:UInt32.self).littleEndian })
        r.i += 8
        guard original == expected, compressed <= r.bytes.count-r.i else { throw invalid }
        let end = r.i+compressed
        var out = [UInt8]()
        out.reserveCapacity(expected)
        func next(_ input: inout Reader) throws -> Int {
            guard input.i < end else { throw invalid }
            defer { input.i += 1 }
            return Int(input.bytes[input.i])
        }
        while r.i < end {
            let control = try next(&r)
            if control < 32 {
                let n = control+1
                guard n <= end-r.i, n <= expected-out.count else { throw invalid }
                out.append(contentsOf:r.bytes[r.i..<(r.i+n)])
                r.i += n
            } else {
                var n = 2 + (control >> 5)
                if n == 9 { n += try next(&r) }
                let offset = try ((control & 31) << 8) + next(&r) + 1
                guard offset <= out.count, n <= expected-out.count else { throw invalid }
                for _ in 0..<n { out.append(out[out.count-offset]) }
            }
        }
        guard out.count == expected else { throw invalid }
        return Data(out)
    }

    private static func ply(_ r: inout Reader) throws -> ([Point],[UInt32]) {
        struct Property {
            let element: Scalar
            let list: Scalar?
            let name: String
        }
        var groups: [(name:String, count:Int, properties:[Property])] = []
        var format = ""
        for row in try r.header(through:"end_header") {
            switch row[0] {
            case "format" where row.count == 3: format = row[1]
            case "element" where row.count == 3:
                guard let n = Int(row[2]), (0...maxVertices).contains(n) else { throw invalid }
                groups.append((row[1],n,[]))
            case "property":
                guard !groups.isEmpty, row.count == 3 || (row.count == 5 && row[1] == "list") else { throw invalid }
                let type = try Scalar(row[row.count-2])
                let count = row.count == 5 ? try Scalar(row[2]) : nil
                groups[groups.count-1].properties.append(Property(element:type,list:count,name:row[row.count-1]))
            default: break
            }
        }
        r.ascii = format == "ascii"
        r.big = format == "binary_big_endian"
        guard r.ascii || r.big || format == "binary_little_endian" else { throw invalid }
        var points: [Point] = [], indices: [UInt32] = []
        for group in groups {
            guard !group.properties.isEmpty else { throw invalid }
            if group.name == "vertex" {
                let names = group.properties.map(\.name)
                guard points.isEmpty, let x = names.firstIndex(of:"x"), let y = names.firstIndex(of:"y"),
                      let z = names.firstIndex(of:"z"), group.properties.allSatisfy({$0.list == nil}) else { throw invalid }
                var row = [Float](repeating:0,count:names.count)
                points.reserveCapacity(group.count)
                for _ in 0..<group.count {
                    for k in row.indices { row[k] = try r.scalar(group.properties[k].element) }
                    points.append(Point(row[x],row[y],row[z]))
                }
            } else {
                for _ in 0..<group.count {
                    for field in group.properties {
                        guard let list = field.list else { _ = try r.scalar(field.element); continue }
                        let n = try r.integer(list, below:65)
                        if group.name == "face", ["vertex_indices","vertex_index"].contains(field.name) {
                            let face = try (0..<n).map { _ in try r.integer(field.element, below:points.count) }
                            try triangulate(face, into:&indices)
                        } else {
                            for _ in 0..<n { _ = try r.scalar(field.element) }
                        }
                    }
                }
            }
        }
        return (points,indices)
    }

    /// Wavefront OBJ position indices only. Never load referenced texture or material paths.
    private static func obj(_ bytes: Data) throws -> ([Point],[UInt32]) {
        var points: [Point] = [], indices: [UInt32] = []
        var i = 0
        while i < bytes.count {
            let end = bytes[i...].firstIndex(of:10) ?? bytes.count
            guard end - i <= 65536 else { throw invalid }
            let line = String(decoding:bytes[i..<end].prefix(while:{$0 != 35}),as:UTF8.self)
            i = end + 1
            let row = line.split(whereSeparator:\.isWhitespace)
            switch row.first {
            case "v":
                guard points.count < maxVertices, row.count >= 4,
                      let x = Float(row[1]), let y = Float(row[2]), let z = Float(row[3]) else { throw invalid }
                points.append(Point(x,y,z))
            case "f":
                guard row.count <= 65 else { throw invalid }
                let face = try row.dropFirst().map { field -> Int in
                    guard let n = Int(field.prefix(while:{$0 != "/"})), n != 0, n >= -points.count, n <= points.count
                    else { throw invalid }
                    return n < 0 ? points.count+n : n-1
                }
                try triangulate(face,into:&indices)
            default: continue
            }
        }
        return (points,indices)
    }

    private static func triangulate(_ face:[Int],into indices: inout [UInt32]) throws {
        guard face.count >= 3, indices.count/3+face.count-2 <= maxFaces else { throw invalid }
        for i in 2..<face.count {
            indices.append(UInt32(face[0]))
            indices.append(UInt32(face[i-1]))
            indices.append(UInt32(face[i]))
        }
    }
}
