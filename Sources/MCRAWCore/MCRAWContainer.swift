import Foundation
import CryptoKit

/// Header-only parser for MotionCam `.mcraw` containers (container version 3).
///
/// Layout (little-endian):
///   Header  { char ident[7] = "MOTION "; uint8 version }        // 8 bytes
///   Item    { uint32 type; uint32 size } + payload              // type 3 = METADATA (container JSON)
///   ... frame blocks: BUFFER(2) payload then METADATA(3) JSON ...
///   ... audio/gyro/accel/OIS indexes ...
///   Item{type=0} + BufferIndex{ int32 magic; int32 numOffsets; int64 indexDataOffset }
///   BufferOffset[numOffsets] { int64 offset; int64 timestamp }
///
/// Nothing here touches pixel data, so a multi-gigabyte clip is indexed with a handful of seeks.
public struct MCRAWContainer {
    public static let itemHeaderSize = 8
    public static let bufferIndexSize = 16
    public static let indexMagic: Int32 = Int32(bitPattern: 0x8A905612)
    public static let supportedVersion: UInt8 = 3

    public struct FrameOffset: Sendable, Equatable {
        public let offset: Int64
        public let timestampNs: Int64
    }

    public struct FrameMeta: Sendable {
        public let width: Int
        public let height: Int
        public let iso: Int
        public let exposureTimeNs: Double
        public let focusDistance: Double
        public let isBinned: Bool
        public let compressionType: Int
        public let asShotNeutral: [Double]
    }

    public let containerVersion: UInt8
    public let metadata: [String: Any]      // container/camera metadata JSON
    public let offsets: [FrameOffset]       // sorted by timestamp
    public let fileSize: Int64
    public let metadataFingerprint: String
    /// Where the container starts in its file: 0 for a `.mcraw`, later when a MotionCam MOV holds it.
    public var base: Int64 = 0

    /// Stable identity for a recording: first frame timestamp + frame count + size + hash of the
    /// container metadata. Unlike inode/path/mtime this survives copies, renames, exFAT mounts and
    /// moves between drives — and it costs no extra I/O, because all four inputs are already read.
    public var fingerprint: String {
        "\(offsets.first?.timestampNs ?? 0)-\(offsets.count)-\(fileSize)-\(metadataFingerprint)"
    }

    public var frameCount: Int { offsets.count }

    public var durationSeconds: Double? {
        guard let first = offsets.first, let last = offsets.last, frameCount > 1 else { return nil }
        return Double(last.timestampNs - first.timestampNs) / 1e9
    }

    public var medianFrameRate: Double? {
        guard frameCount > 2 else { return nil }
        var deltas = [Int64]()
        deltas.reserveCapacity(frameCount - 1)
        for i in 1..<frameCount { deltas.append(offsets[i].timestampNs - offsets[i-1].timestampNs) }
        let sorted = deltas.sorted()
        let median = sorted[sorted.count / 2]
        guard median > 0 else { return nil }
        return 1e9 / Double(median)
    }

    // MARK: - Parsing

    public enum ParseError: Error, CustomStringConvertible {
        case tooSmall
        case badIdent(String)
        case unsupportedVersion(UInt8)
        case truncated(String)
        case badIndex(Int32)
        case badJSON(String)

        public var description: String {
            switch self {
            case .tooSmall: "file too small to be an mcraw container"
            case .badIdent(let s): "not an mcraw container (ident=\(s))"
            case .unsupportedVersion(let v): "unsupported container version \(v)"
            case .truncated(let s): "truncated while reading \(s)"
            case .badIndex(let m): "corrupt frame index (magic=\(String(m, radix: 16)))"
            case .badJSON(let s): "bad JSON: \(s)"
            }
        }
    }

    /// The recording at `url`: a `.mcraw`, or a MotionCam MOV that holds one.
    public static func parse(url: URL) throws -> MCRAWContainer {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        if MotionCamMovie.rawStem(filename: url.lastPathComponent) != nil, let payload = MotionCamMovie.read(url: url)?.payload {
            return try parse(handle: fh, size: payload.upperBound - payload.lowerBound, base: payload.lowerBound)
        }
        let size = Int64(try fh.seekToEnd())   // of the file itself, also when `url` is a link to it
        return try parse(handle: fh, size: size)
    }

    public static func parse(handle fh: FileHandle, size: Int64, base: Int64 = 0) throws -> MCRAWContainer {
        guard size >= 40 else { throw ParseError.tooSmall }

        try fh.seek(toOffset: UInt64(base))
        guard let head = try fh.read(upToCount: 8), head.count == 8 else { throw ParseError.truncated("header") }
        let ident = String(decoding: head[0..<7], as: UTF8.self)
        guard ident == "MOTION " else { throw ParseError.badIdent(ident) }
        let version = head[7]
        guard version == supportedVersion else { throw ParseError.unsupportedVersion(version) }

        // Container metadata item
        guard let item = try readItem(fh), item.type == 3 else { throw ParseError.truncated("container metadata item") }
        guard item.size < 32 * 1024 * 1024 else { throw ParseError.truncated("container metadata too large") }
        guard let jsonData = try fh.read(upToCount: Int(item.size)), jsonData.count == Int(item.size) else {
            throw ParseError.truncated("container metadata")
        }
        guard let json = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] else {
            throw ParseError.badJSON("container metadata")
        }

        // Canonical serialisation, so the hash is stable across runs and JSON key ordering.
        var metaHash = "0"
        if let canonical = try? JSONSerialization.data(withJSONObject: json, options: [.sortedKeys]) {
            metaHash = SHA256.hash(data: canonical).prefix(8).map { String(format: "%02x", $0) }.joined()
        }

        // Frame index lives in the last 24 bytes: Item(8) + BufferIndex(16)
        try fh.seek(toOffset: UInt64(base + size - Int64(bufferIndexSize + itemHeaderSize)))
        guard let idxItem = try readItem(fh), idxItem.type == 0 else { throw ParseError.truncated("frame index item") }
        guard let idxBytes = try fh.read(upToCount: bufferIndexSize), idxBytes.count == bufferIndexSize else {
            throw ParseError.truncated("frame index")
        }
        let magic = idxBytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int32.self) }
        guard magic == indexMagic else { throw ParseError.badIndex(magic) }
        let numOffsets = idxBytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int32.self) }
        let indexDataOffset = idxBytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Int64.self) }
        // An index may sit exactly at EOF when the container holds no frames.
        guard numOffsets >= 0, indexDataOffset > 0, indexDataOffset <= size else { throw ParseError.badIndex(magic) }

        // A recording that was aborted at start writes a header, its metadata and an index that
        // claims zero frames — a real file on disk, and a valid container, just empty. Refusing it
        // as "truncated" hides an aborted take from the library instead of showing it as one.
        if numOffsets == 0 {
            return MCRAWContainer(containerVersion: version, metadata: json, offsets: [],
                                  fileSize: size, metadataFingerprint: metaHash, base: base)
        }

        try fh.seek(toOffset: UInt64(base + indexDataOffset))
        let tableSize = Int(numOffsets) * 16
        guard tableSize < 512 * 1024 * 1024,
              let table = try fh.read(upToCount: tableSize), table.count == tableSize else {
            throw ParseError.truncated("frame offset table")
        }
        var offsets = [FrameOffset]()
        offsets.reserveCapacity(Int(numOffsets))
        table.withUnsafeBytes { raw in
            for i in 0..<Int(numOffsets) {
                let base = i * 16
                let off = raw.loadUnaligned(fromByteOffset: base, as: Int64.self)
                let ts = raw.loadUnaligned(fromByteOffset: base + 8, as: Int64.self)
                offsets.append(FrameOffset(offset: off, timestampNs: ts))
            }
        }
        offsets.sort { $0.timestampNs < $1.timestampNs }

        return MCRAWContainer(containerVersion: version, metadata: json, offsets: offsets,
                              fileSize: size, metadataFingerprint: metaHash, base: base)
    }

    static func readItem(_ fh: FileHandle) throws -> (type: UInt32, size: UInt32)? {
        guard let b = try fh.read(upToCount: itemHeaderSize), b.count == itemHeaderSize else { return nil }
        return (b.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) },
                b.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) })
    }

    // MARK: - Per-frame metadata

    /// Reads metadata JSON for the frame nearest `fraction` through the clip.
    /// Each read is: seek to frame offset, skip BUFFER payload, read METADATA item.
    public func frameMetadata(at fraction: Double = 0, handle fh: FileHandle) throws -> FrameMeta? {
        guard !offsets.isEmpty else { return nil }
        let i = min(max(Int(Double(offsets.count - 1) * fraction), 0), offsets.count - 1)
        return try frameMetadata(index: i, handle: fh)
    }

    public func frameMetadata(index i: Int, handle fh: FileHandle) throws -> FrameMeta? {
        guard i >= 0, i < offsets.count else { return nil }
        try fh.seek(toOffset: UInt64(base + offsets[i].offset))
        guard let buf = try Self.readItem(fh), buf.type == 2 else { return nil }
        try fh.seek(toOffset: UInt64(base + offsets[i].offset) + UInt64(Self.itemHeaderSize) + UInt64(buf.size))
        guard let metaItem = try Self.readItem(fh), metaItem.type == 3 else { return nil }
        guard metaItem.size < 8 * 1024 * 1024,
              let data = try fh.read(upToCount: Int(metaItem.size)),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        return FrameMeta(
            width: j["width"] as? Int ?? 0,
            height: j["height"] as? Int ?? 0,
            iso: j["iso"] as? Int ?? 0,
            exposureTimeNs: j["exposureTime"] as? Double ?? 0,
            focusDistance: j["focusDistance"] as? Double ?? 0,
            isBinned: j["isBinned"] as? Bool ?? true,
            compressionType: j["compressionType"] as? Int ?? 0,
            asShotNeutral: j["asShotNeutral"] as? [Double] ?? []
        )
    }

    // MARK: - Metadata helpers

    public func double(_ key: String) -> Double? { metadata[key] as? Double ?? (metadata[key] as? Int).map(Double.init) }
    public func doubleArray(_ key: String) -> [Double]? { metadata[key] as? [Double] }
    public func string(_ key: String) -> String? { metadata[key] as? String }
    public var extraData: [String: Any] { metadata["extraData"] as? [String: Any] ?? [:] }
    public var postProcess: [String: Any] {
        extraData["postProcessSettings"] as? [String: Any] ?? [:]
    }
    /// The iPhone app writes `unknown` in the device profile and names the phone in its build facts instead.
    public var deviceModel: String? {
        let profile = (metadata["deviceSpecificProfile"] as? [String: Any])?["deviceModel"] as? String
        guard profile == nil || profile == "unknown" else { return profile }
        return (postProcess["metadata"] as? [String: Any])?["buildModel"] as? String ?? string("uniqueCameraModel") ?? profile
    }
    public var cameraId: String? {
        (metadata["deviceSpecificProfile"] as? [String: Any])?["cameraId"] as? String
    }
}

/// MotionCam names clips `YYMMDD_HHMMSS_VIDEO_<focal>mm.mcraw`, and the container's own
/// timestamps are device-uptime nanoseconds rather than wall clock — so the filename is
/// the only reliable capture date.
public enum FilenameTimestamp {
    public static func parse(_ filename: String) -> Date? {
        let stem = (filename as NSString).deletingPathExtension
        let parts = stem.split(separator: "_")
        // 6 digits is `yyMMdd` (MCRAW); 8 is `yyyyMMdd`, which DirectLog files also use.
        guard let first = parts.first, first.count == 6 || first.count == 8 else { return nil }
        let digits = Array(first)
        guard digits.allSatisfy(\.isNumber) else { return nil }
        var year: Int
        var monthDay: ArraySlice<Character>
        if digits.count == 8 {
            year = Int(String(digits[0...3]))!
            monthDay = digits[4...7]
        } else {
            year = 2000 + Int(String(digits[0...1]))!
            monthDay = digits[2...5]
        }
        let mm = Int(String(monthDay[monthDay.startIndex ..< monthDay.index(monthDay.startIndex, offsetBy: 2)]))!
        let dd = Int(String(monthDay[monthDay.index(monthDay.startIndex, offsetBy: 2)...]))!
        var hour = 0, minute = 0, second = 0
        if parts.count > 1 {
            let t = Array(parts[1])
            if t.count == 6, t.allSatisfy(\.isNumber) {
                hour = Int(String(t[0...1]))!
                minute = Int(String(t[2...3]))!
                second = Int(String(t[4...5]))!
            }
        }
        guard (1...12).contains(mm), (1...31).contains(dd), hour < 24, minute < 60, second < 60 else { return nil }
        var comps = DateComponents()
        comps.year = year; comps.month = mm; comps.day = dd
        comps.hour = hour; comps.minute = minute; comps.second = second
        return Calendar(identifier: .gregorian).date(from: comps)
    }
}
