import Foundation
import simd

/// Writes a clip's grade into an exported DNG, so the still opens in a raw developer already graded.
///
/// A DNG stays raw: the Bayer data is never touched. The grade travels in the places raw developers read:
///
/// - **White balance → `AsShotNeutral`.** Solved with the DNG's own matrices (`CameraColour` built from the
///   file's tags), so the Kelvin set in Develop is the Kelvin Lightroom, Camera Raw or Resolve shows. Every
///   raw developer honours this tag: it is the most exact part of the grade, a true raw white balance.
/// - **Exposure → `BaselineExposure`.** The DNG tag for "this file renders this many stops brighter"; added
///   to any baseline already there.
/// - **Tone and colour → XMP Camera Raw settings** (`crs:Contrast2012`, `Highlights2012`, `Shadows2012`,
///   `Whites2012`, `Blacks2012`, `Saturation`, `Vibrance`). Lightroom and Camera Raw apply them on import as
///   their own sliders; other developers ignore them. Same names and direction, Adobe's curves.
///
/// The file is rewritten with a new first IFD appended at the end: the old IFD's values stay where they
/// are, so nothing the image data or other tags point at moves.
public enum DNGGrade {
    public enum Failure: Error, CustomStringConvertible, Equatable {
        case notTIFF, badIFD, noColour
        public var description: String {
            switch self {
            case .notTIFF: return "not a TIFF/DNG file"
            case .badIFD: return "the DNG's first IFD could not be read"
            case .noColour: return "the DNG has no colour profile to solve a white balance with"
            }
        }
    }

    /// What was written, for the notice after an export.
    public struct Summary: Equatable, Sendable {
        public var temperature: Double?
        public var tint: Double?
        public var exposure: Double
        public var xmp: Bool
        public var isEmpty: Bool { temperature == nil && tint == nil && exposure == 0 && !xmp }

        public var line: String {
            var parts: [String] = []
            if let temperature { parts.append(String(format: "%.0f K", temperature)) }
            if let tint { parts.append(String(format: "tint %+.0f", tint)) }
            if exposure != 0 { parts.append(String(format: "%+.2f EV", exposure)) }
            if xmp { parts.append("tone for Lightroom") }
            return parts.isEmpty ? "as shot" : parts.joined(separator: ", ")
        }
    }

    static let tagXMP: UInt16 = 700
    static let tagAsShotNeutral: UInt16 = 50728
    static let tagBaselineExposure: UInt16 = 50730

    /// Applies `grade` to the DNG at `url` in place. A default grade leaves the file untouched.
    @discardableResult
    public static func apply(_ grade: Grade, to url: URL) throws -> Summary {
        let g = grade.clamped()
        var data = try Data(contentsOf: url)
        var tiff = try TIFF(data)
        var summary = Summary(temperature: nil, tint: nil, exposure: 0, xmp: false)

        if g.temperature != nil || g.tint != nil {
            guard let colour = colour(from: tiff) else { throw Failure.noColour }
            let t = g.temperature ?? colour.asShot.temperature
            let tint = g.tint ?? colour.asShot.tint
            guard let n = colour.neutral(temperature: t, tint: tint) else { throw Failure.noColour }
            tiff.set(tagAsShotNeutral, type: 5, count: 3, value: [n.x, n.y, n.z].flatMap { rational($0) })
            summary.temperature = g.temperature
            summary.tint = g.tint
        }
        if g.exposure != 0 {
            let base = tiff.srationals(tagBaselineExposure)?.first ?? 0
            tiff.set(tagBaselineExposure, type: 10, count: 1, value: srational(base + g.exposure))
            summary.exposure = g.exposure
        }
        if let packet = xmp(g) {
            let bytes = Array(packet.utf8)
            tiff.set(tagXMP, type: 1, count: bytes.count, raw: bytes)
            summary.xmp = true
        }
        guard !summary.isEmpty else { return summary }
        try tiff.write(into: &data)
        try data.write(to: url, options: .atomic)
        return summary
    }

    /// The file's own profile: what any raw developer will solve the white with.
    static func colour(from tiff: TIFF) -> CameraColour? {
        var meta: [String: Any] = [:]
        let names: [(UInt16, String)] = [(50721, "colorMatrix1"), (50722, "colorMatrix2"),
                                         (50723, "calibrationMatrix1"), (50724, "calibrationMatrix2"),
                                         (50964, "forwardMatrix1"), (50965, "forwardMatrix2")]
        for (tag, key) in names { if let v = tiff.srationals(tag), v.count == 9 { meta[key] = v } }
        if let v = tiff.shorts(50778)?.first { meta["colorIlluminant1"] = v }
        if let v = tiff.shorts(50779)?.first { meta["colorIlluminant2"] = v }
        if let v = tiff.rationals(50727), v.count == 3 { meta["analogBalance"] = v }
        guard let neutral = tiff.rationals(tagAsShotNeutral), neutral.count == 3 else { return nil }
        return CameraColour(metadata: meta, asShotNeutral: neutral)
    }

    /// Camera Raw settings for the sliders a raw tag cannot carry; nil when they are all at zero.
    static func xmp(_ g: Grade) -> String? {
        let fields: [(String, Double)] = [("Contrast2012", g.contrast), ("Highlights2012", g.highlights),
                                          ("Shadows2012", g.shadows), ("Whites2012", g.whites),
                                          ("Blacks2012", g.blacks), ("Saturation", g.saturation),
                                          ("Vibrance", g.vibrance), ("Clarity2012", g.clarity)]
        guard fields.contains(where: { $0.1 != 0 }) else { return nil }
        // Every field, zeros included, so Lightroom's sliders land in a known state; Adobe writes 0 unsigned.
        let attrs = fields.map { name, v -> String in
            let r = v.rounded()
            return "   crs:\(name)=\"\(r == 0 ? "0" : String(format: "%+.0f", r))\""
        }.joined(separator: "\n")
        return """
            <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
            <x:xmpmeta xmlns:x="adobe:ns:meta/" x:xmptk="MCVault">
             <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
              <rdf:Description rdf:about=""
               xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
               crs:Version="15.0"
               crs:ProcessVersion="11.0"
               crs:WhiteBalance="As Shot"
               crs:HasSettings="True"
            \(attrs)/>
             </rdf:RDF>
            </x:xmpmeta>
            <?xpacket end="w"?>
            """
    }

    static func rational(_ v: Double) -> [UInt32] {
        [UInt32(max(0, min(4_294, v)) * 1_000_000 + 0.5), 1_000_000]
    }

    static func srational(_ v: Double) -> [UInt32] {
        [UInt32(bitPattern: Int32((max(-2_000, min(2_000, v)) * 1_000_000).rounded())), 1_000_000]
    }

    // MARK: - A minimal TIFF first-IFD editor

    struct TIFF {
        struct Entry {
            var tag: UInt16
            var type: UInt16
            var count: UInt32
            /// The 4-byte value field as stored (inline value or offset).
            var field: [UInt8]
            /// Bytes for a new value, written when the IFD is rebuilt; nil keeps `field` as is.
            var payload: [UInt8]?
        }

        let little: Bool
        let data: Data
        var entries: [Entry]
        let nextIFD: UInt32

        init(_ data: Data) throws {
            guard data.count >= 8 else { throw Failure.notTIFF }
            let b = [UInt8](data.prefix(4))
            if b == [0x49, 0x49, 42, 0] { little = true }
            else if b == [0x4D, 0x4D, 0, 42] { little = false }
            else { throw Failure.notTIFF }
            self.data = data
            let off = Int(Self.u32(data, 4, little))
            guard off + 2 <= data.count else { throw Failure.badIFD }
            let n = Int(Self.u16(data, off, little))
            guard off + 2 + n * 12 + 4 <= data.count else { throw Failure.badIFD }
            let le = little
            entries = (0 ..< n).map { i in
                let e = off + 2 + i * 12
                return Entry(tag: Self.u16(data, e, le), type: Self.u16(data, e + 2, le),
                             count: Self.u32(data, e + 4, le), field: [UInt8](data[e + 8 ..< e + 12]), payload: nil)
            }
            nextIFD = Self.u32(data, off + 2 + n * 12, le)
        }

        static func u16(_ d: Data, _ o: Int, _ le: Bool) -> UInt16 {
            let a = UInt16(d[d.startIndex + o]), b = UInt16(d[d.startIndex + o + 1])
            return le ? a | b << 8 : a << 8 | b
        }

        static func u32(_ d: Data, _ o: Int, _ le: Bool) -> UInt32 {
            (0 ..< 4).reduce(UInt32(0)) { acc, i in
                let byte = UInt32(d[d.startIndex + o + i])
                return le ? acc | byte << (8 * UInt32(i)) : acc << 8 | byte
            }
        }

        static func size(of type: UInt16) -> Int {
            switch type {
            case 1, 2, 6, 7: return 1
            case 3, 8: return 2
            case 4, 9, 11: return 4
            case 5, 10, 12: return 8
            default: return 1
            }
        }

        /// The raw bytes of a tag's value.
        func bytes(_ tag: UInt16) -> [UInt8]? {
            guard let e = entries.first(where: { $0.tag == tag }) else { return nil }
            if let p = e.payload { return p }
            let len = Int(e.count) * Self.size(of: e.type)
            if len <= 4 { return Array(e.field.prefix(len)) }
            let off = Int(Self.u32(Data(e.field), 0, little))
            guard off + len <= data.count else { return nil }
            return [UInt8](data[off ..< off + len])
        }

        func shorts(_ tag: UInt16) -> [Int]? {
            guard let b = bytes(tag), entries.first(where: { $0.tag == tag })?.type == 3 else { return nil }
            let d = Data(b)
            return (0 ..< b.count / 2).map { Int(Self.u16(d, $0 * 2, little)) }
        }

        func rationals(_ tag: UInt16) -> [Double]? {
            guard let b = bytes(tag), entries.first(where: { $0.tag == tag })?.type == 5 else { return nil }
            let d = Data(b)
            return (0 ..< b.count / 8).map {
                let den = Self.u32(d, $0 * 8 + 4, little)
                return den == 0 ? 0 : Double(Self.u32(d, $0 * 8, little)) / Double(den)
            }
        }

        func srationals(_ tag: UInt16) -> [Double]? {
            guard let b = bytes(tag), entries.first(where: { $0.tag == tag })?.type == 10 else { return nil }
            let d = Data(b)
            return (0 ..< b.count / 8).map {
                let den = Int32(bitPattern: Self.u32(d, $0 * 8 + 4, little))
                return den == 0 ? 0 : Double(Int32(bitPattern: Self.u32(d, $0 * 8, little))) / Double(den)
            }
        }

        /// Sets a tag from 32-bit words (RATIONAL / SRATIONAL pairs).
        mutating func set(_ tag: UInt16, type: UInt16, count: Int, value: [UInt32]) {
            var raw: [UInt8] = []
            for w in value {
                let bytes = (0 ..< 4).map { UInt8((w >> (8 * UInt32($0))) & 0xFF) }
                raw += little ? bytes : bytes.reversed()
            }
            set(tag, type: type, count: count, raw: raw)
        }

        mutating func set(_ tag: UInt16, type: UInt16, count: Int, raw: [UInt8]) {
            let entry = Entry(tag: tag, type: type, count: UInt32(count), field: [0, 0, 0, 0], payload: raw)
            if let i = entries.firstIndex(where: { $0.tag == tag }) { entries[i] = entry }
            else { entries.append(entry); entries.sort { $0.tag < $1.tag } }
        }

        func word(_ v: UInt32) -> [UInt8] {
            let b = (0 ..< 4).map { UInt8((v >> (8 * UInt32($0))) & 0xFF) }
            return little ? b : b.reversed()
        }

        func half(_ v: UInt16) -> [UInt8] {
            little ? [UInt8(v & 0xFF), UInt8(v >> 8)] : [UInt8(v >> 8), UInt8(v & 0xFF)]
        }

        /// Appends new values and a rebuilt IFD to `out` and points the header at it.
        func write(into out: inout Data) throws {
            if out.count % 2 == 1 { out.append(0) }
            var fields: [[UInt8]] = []
            for e in entries {
                guard let p = e.payload else { fields.append(e.field); continue }
                if p.count <= 4 {
                    fields.append(p + Array(repeating: 0, count: 4 - p.count))
                } else {
                    guard out.count + p.count < Int(UInt32.max) else { throw Failure.badIFD }
                    fields.append(word(UInt32(out.count)))
                    out.append(contentsOf: p)
                    if out.count % 2 == 1 { out.append(0) }
                }
            }
            let ifd = UInt32(out.count)
            var block = half(UInt16(entries.count))
            for (e, f) in zip(entries, fields) {
                block += half(e.tag) + half(e.type) + word(e.count) + f
            }
            block += word(nextIFD)
            out.append(contentsOf: block)
            let header = word(ifd)
            out.replaceSubrange(4 ..< 8, with: header)
        }
    }
}
