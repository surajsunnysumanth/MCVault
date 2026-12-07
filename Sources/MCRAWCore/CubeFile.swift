import Foundation

/// A 3D `.cube` LUT, parsed once and shared by import, both renderers and the look swatches.
///
/// Accepted: `TITLE`, `#` comments, `LUT_3D_SIZE n` (2...129), `DOMAIN_MIN`/`DOMAIN_MAX` of exactly 0 and 1,
/// any run of spaces or tabs between fields, CRLF line ends, a UTF-8 BOM and scientific notation. The body
/// must hold exactly n³ finite RGB triples, red varying fastest, as Resolve and ffmpeg write it.
///
/// Rejected, each with a sentence a person can act on (`Problem`): 1D LUTs and 1D shapers, `LUT_3D_INPUT_RANGE`,
/// domains other than 0...1, Resolve's video-range flags, unknown keywords, and any count that is not n³.
/// Output values outside 0...1 are kept as read and counted in `outOfRange`: both renderers clamp after the
/// lookup, and `LookLibrary` writes clamped nodes into the derived cube both renderers actually load.
public struct CubeFile: Equatable, Sendable {
    public var title: String?
    public var size: Int
    /// float4 per node (r, g, b, 0) in file order, red fastest: the layout `MetalFrameRenderer` indexes.
    public var values: [Float]
    /// Output components that fell outside 0...1.
    public var outOfRange: Int = 0

    public static let sizeRange = 2 ... 129
    /// Above this the table costs real memory (65³ is 4.4 MB of float4); still accepted, worth a mention.
    public static let largeSize = 65

    public init(title: String? = nil, size: Int, values: [Float]) {
        self.title = title
        self.size = size
        self.values = values
        outOfRange = values.enumerated().reduce(0) { n, e in
            e.offset % 4 == 3 || (0 ... 1).contains(e.element) ? n : n + 1
        }
    }

    /// Why a file cannot be used, in words for the import review.
    public enum Problem: Error, Equatable, CustomStringConvertible, Sendable {
        case unreadable(String)
        case notText
        case noSize
        case sizeOutOfRange(Int)
        case shaper1D
        case inputRange
        case domain(String)
        case videoRange
        case unknownKeyword(String, line: Int)
        case badEntry(line: Int)
        case nonFinite(line: Int)
        case dataBeforeSize(line: Int)
        case count(expected: Int, found: Int)

        public var description: String {
            switch self {
            case .unreadable(let why): return "The file could not be read (\(why))."
            case .notText: return "This is not a text .cube file."
            case .noSize: return "No LUT_3D_SIZE line, so this is not a 3D cube MCVault can read."
            case .sizeOutOfRange(let n): return "LUT_3D_SIZE \(n) is outside 2–129."
            case .shaper1D: return "This file has a 1D LUT or 1D shaper, which MCVault doesn't read yet."
            case .inputRange: return "LUT_3D_INPUT_RANGE isn't supported; export the cube with a 0–1 input range."
            case .domain(let d): return "Its input domain is \(d); MCVault reads 0–1 cubes only."
            case .videoRange: return "It is flagged for video-range input or output, which MCVault doesn't read."
            case .unknownKeyword(let k, let line): return "Unknown keyword “\(k)” on line \(line)."
            case .badEntry(let line): return "Line \(line) is not three numbers."
            case .nonFinite(let line): return "Line \(line) holds a value that is not a finite number."
            case .dataBeforeSize(let line): return "Line \(line) has values before LUT_3D_SIZE."
            case .count(let e, let f): return "Expected \(e.formatted()) entries for its size, found \(f.formatted())."
            }
        }

        /// The import review's one-liner.
        public var short: String {
            switch self {
            case .shaper1D: return "1D shaper not supported"
            case .inputRange: return "LUT_3D_INPUT_RANGE not supported"
            case .domain: return "input domain is not 0–1"
            case .videoRange: return "video-range cube not supported"
            case .count: return "wrong number of entries"
            case .noSize: return "not a 3D cube"
            case .sizeOutOfRange: return "size outside 2–129"
            default: return description
            }
        }
    }

    public var entryCount: Int { values.count / 4 }

    // MARK: reading

    public static func load(_ url: URL) throws -> CubeFile {
        let data: Data
        do { data = try Data(contentsOf: url) } catch { throw Problem.unreadable(error.localizedDescription) }
        return try parse(data)
    }

    public static func parse(_ text: String) throws -> CubeFile { try parse(Data(text.utf8)) }

    /// Byte-level: a 65³ cube is 275k lines, and String splitting plus `Float(_:)` per field is what made the
    /// old parser slow. `strtof` reads scientific notation and skips tabs; lines are cut in place so it can
    /// never read past the end of one.
    public static func parse(_ data: Data) throws -> CubeFile {
        let n = data.count
        var bytes = [CChar](repeating: 0, count: n + 1)
        data.withUnsafeBytes { raw in
            if let base = raw.baseAddress { memcpy(&bytes, base, n) }
        }
        if bytes.prefix(min(n, 4096)).contains(0) { throw Problem.notText }
        var start = 0
        if n >= 3, UInt8(bitPattern: bytes[0]) == 0xEF, UInt8(bitPattern: bytes[1]) == 0xBB,
           UInt8(bitPattern: bytes[2]) == 0xBF { start = 3 }

        var title: String?
        var size = 0
        var values: [Float] = []
        var outOfRange = 0

        try bytes.withUnsafeMutableBufferPointer { buf in
            let base = buf.baseAddress!
            var i = start
            var lineNo = 0
            while i < n {
                var j = i
                while j < n && base[j] != 10 { j += 1 }
                base[j] = 0
                if j > i && base[j - 1] == 13 { base[j - 1] = 0 }
                lineNo += 1
                defer { i = j + 1 }

                var p = base + i
                while p.pointee == 32 || p.pointee == 9 { p += 1 }
                let c = UInt8(bitPattern: p.pointee)
                if c == 0 || c == UInt8(ascii: "#") { continue }

                let numeric = (c >= 48 && c <= 57) || c == UInt8(ascii: "-") || c == UInt8(ascii: "+")
                    || c == UInt8(ascii: ".")
                if !numeric {
                    // A keyword line. Its token ends at whitespace.
                    var q = p
                    while q.pointee != 0 && q.pointee != 32 && q.pointee != 9 { q += 1 }
                    let token = String(decoding: UnsafeRawBufferPointer(start: p, count: q - p), as: UTF8.self)
                    let key = token.uppercased()
                    let rest = String(cString: q).trimmingCharacters(in: .whitespaces)
                    switch key {
                    case "TITLE":
                        title = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    case "LUT_3D_SIZE":
                        guard let v = Int(rest) else { throw Problem.noSize }
                        guard sizeRange.contains(v) else { throw Problem.sizeOutOfRange(v) }
                        guard values.isEmpty else { throw Problem.badEntry(line: lineNo) }
                        size = v
                        values.reserveCapacity(v * v * v * 4)
                    case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE":
                        throw Problem.shaper1D
                    case "LUT_3D_INPUT_RANGE":
                        throw Problem.inputRange
                    case "LUT_IN_VIDEO_RANGE", "LUT_OUT_VIDEO_RANGE":
                        throw Problem.videoRange
                    case "DOMAIN_MIN", "DOMAIN_MAX":
                        let want: Float = key == "DOMAIN_MIN" ? 0 : 1
                        let parts = rest.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { Float($0) }
                        guard parts.count == 3, parts.allSatisfy({ $0 == want }) else {
                            throw Problem.domain("\(key) \(rest)")
                        }
                    default:
                        // `nan` / `inf` start with a letter but are numbers, just not usable ones.
                        if strtof(p, nil).isNaN || ["INF", "-INF", "INFINITY", "NAN"].contains(key) {
                            throw Problem.nonFinite(line: lineNo)
                        }
                        throw Problem.unknownKeyword(token, line: lineNo)
                    }
                    continue
                }

                guard size > 0 else { throw Problem.dataBeforeSize(line: lineNo) }
                var triple: (Float, Float, Float) = (0, 0, 0)
                for k in 0 ..< 3 {
                    var end: UnsafeMutablePointer<CChar>?
                    let v = strtof(p, &end)
                    guard let e = end, e != p else { throw Problem.badEntry(line: lineNo) }
                    guard v.isFinite else { throw Problem.nonFinite(line: lineNo) }
                    p = e
                    switch k { case 0: triple.0 = v; case 1: triple.1 = v; default: triple.2 = v }
                }
                while p.pointee == 32 || p.pointee == 9 { p += 1 }
                guard p.pointee == 0 || p.pointee == CChar(UInt8(ascii: "#")) else {
                    throw Problem.badEntry(line: lineNo)
                }
                for v in [triple.0, triple.1, triple.2] where v < 0 || v > 1 { outOfRange += 1 }
                values.append(triple.0)
                values.append(triple.1)
                values.append(triple.2)
                values.append(0)
            }
        }
        guard size > 0 else { throw Problem.noSize }
        let expected = size * size * size
        guard values.count == expected * 4 else { throw Problem.count(expected: expected, found: values.count / 4) }
        var cube = CubeFile(title: title, size: size, values: [])
        cube.values = values
        cube.outOfRange = outOfRange
        return cube
    }

    // MARK: writing

    /// The file as text, six decimals per component (the precision `ColourLUT` writes). `clamp` limits every
    /// node to 0...1, which is what a derived preview cube wants: both renderers then read identical nodes.
    public func text(clamp: Bool = false, comments: [String] = []) -> String {
        var head = ""
        if let title { head += "TITLE \"\(title.replacingOccurrences(of: "\"", with: "'"))\"\n" }
        for c in comments { head += "# \(c)\n" }
        head += "LUT_3D_SIZE \(size)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        var out = [UInt8](head.utf8)
        out.reserveCapacity(out.count + entryCount * 28)
        var line = [CChar](repeating: 0, count: 96)
        for e in 0 ..< entryCount {
            var r = Double(values[e * 4]), g = Double(values[e * 4 + 1]), b = Double(values[e * 4 + 2])
            if clamp { r = min(1, max(0, r)); g = min(1, max(0, g)); b = min(1, max(0, b)) }
            let len = withVaList([r, g, b]) { vsnprintf(&line, 96, "%.6f %.6f %.6f\n", $0) }
            for k in 0 ..< min(Int(len), 95) { out.append(UInt8(bitPattern: line[k])) }
        }
        return String(decoding: out, as: UTF8.self)
    }

    /// A cube from a function over its nodes (0...1 per axis, red fastest).
    public static func make(size: Int, title: String? = nil, _ f: (Double, Double, Double) -> [Double]) -> CubeFile {
        let d = Double(size - 1)
        var values: [Float] = []
        values.reserveCapacity(size * size * size * 4)
        for b in 0 ..< size {
            for g in 0 ..< size {
                for r in 0 ..< size {
                    let o = f(Double(r) / d, Double(g) / d, Double(b) / d)
                    values += [Float(o[0]), Float(o[1]), Float(o[2]), 0]
                }
            }
        }
        return CubeFile(title: title, size: size, values: values)
    }

    /// The same nodes, each passed through `f` (a per-channel output re-encode).
    public func mapped(_ f: (Float) -> Float) -> CubeFile {
        var copy = self
        for i in 0 ..< values.count where i % 4 != 3 { copy.values[i] = f(values[i]) }
        copy.outOfRange = 0
        return copy
    }

    // MARK: lookup

    /// ffmpeg lut3d's `interp_tetrahedral`, the same maths as the Metal shader, for swatches and tests.
    public func sample(_ r: Double, _ g: Double, _ b: Double) -> [Double] {
        let n = size
        let lmax = Double(n - 1)
        let s = [r, g, b].map { min(max($0 * lmax, 0), lmax) }
        let p = s.map { Int($0) }
        let q = p.map { min($0 + 1, n - 1) }
        let d = zip(s, p).map { $0 - Double($1) }
        func at(_ x: Int, _ y: Int, _ z: Int) -> [Double] {
            let i = ((z * n + y) * n + x) * 4
            return [Double(values[i]), Double(values[i + 1]), Double(values[i + 2])]
        }
        func mix(_ w: [(Double, [Double])]) -> [Double] {
            (0 ..< 3).map { c in w.reduce(0) { $0 + $1.0 * $1.1[c] } }
        }
        let c000 = at(p[0], p[1], p[2]), c111 = at(q[0], q[1], q[2])
        if d[0] > d[1] {
            if d[1] > d[2] {
                return mix([(1 - d[0], c000), (d[0] - d[1], at(q[0], p[1], p[2])),
                            (d[1] - d[2], at(q[0], q[1], p[2])), (d[2], c111)])
            } else if d[0] > d[2] {
                return mix([(1 - d[0], c000), (d[0] - d[2], at(q[0], p[1], p[2])),
                            (d[2] - d[1], at(q[0], p[1], q[2])), (d[1], c111)])
            } else {
                return mix([(1 - d[2], c000), (d[2] - d[0], at(p[0], p[1], q[2])),
                            (d[0] - d[1], at(q[0], p[1], q[2])), (d[1], c111)])
            }
        } else {
            if d[2] > d[1] {
                return mix([(1 - d[2], c000), (d[2] - d[1], at(p[0], p[1], q[2])),
                            (d[1] - d[0], at(p[0], q[1], q[2])), (d[0], c111)])
            } else if d[2] > d[0] {
                return mix([(1 - d[1], c000), (d[1] - d[2], at(p[0], q[1], p[2])),
                            (d[2] - d[0], at(p[0], q[1], q[2])), (d[0], c111)])
            } else {
                return mix([(1 - d[1], c000), (d[1] - d[0], at(p[0], q[1], p[2])),
                            (d[0] - d[2], at(q[0], q[1], p[2])), (d[2], c111)])
            }
        }
    }
}

/// Parsed tables by file, so a seek, a loop or a resume does not re-read and re-parse the cube it was
/// already playing. Keyed by path: every cube the renderers load is content- or version-named
/// (`standard-v3.cube`, `derived/<sha>-<variant>-v1.cube`), so a path never changes meaning under the cache.
public enum LookTableCache {
    private static let lock = NSLock()
    private static var entries: [String: CubeFile] = [:]
    private static var order: [String] = []
    /// Four tables: the standard cube, LOG's still cube, and a couple of user looks being compared.
    static let capacity = 4

    public static func table(for url: URL) throws -> CubeFile {
        let key = url.standardizedFileURL.path
        lock.lock()
        if let hit = entries[key] {
            order.removeAll { $0 == key }
            order.append(key)
            lock.unlock()
            return hit
        }
        lock.unlock()
        let cube = try CubeFile.load(url)
        lock.lock()
        entries[key] = cube
        order.removeAll { $0 == key }
        order.append(key)
        while order.count > capacity { entries[order.removeFirst()] = nil }
        lock.unlock()
        return cube
    }

    /// Drops one file (a look was removed or its derived cube rewritten), or everything.
    public static func evict(_ url: URL? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard let url else { entries.removeAll(); order.removeAll(); return }
        let key = url.standardizedFileURL.path
        entries[key] = nil
        order.removeAll { $0 == key }
    }

    static var count: Int { lock.lock(); defer { lock.unlock() }; return entries.count }
}
