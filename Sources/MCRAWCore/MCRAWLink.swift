import Foundation

/// An MCRAW Link movie: a small, ordinary MOV that stands in for a `.mcraw` in an OFX host, plus a box saying which
/// RAW file it stands for. The MCRAW OFX plug-in, added to the clip in Resolve, reads that box and decodes the
/// RAW itself, so a send needs no DNG mount at all.
///
/// The box, as MCRAW OFX 0.61 documents it (`docs/MCRAW_LINK_CARRIER.md` in its package): a top-level ISO-BMFF
/// `uuid` box in the 64-bit size form, user type `MCRAW-LINK-META1`, then the magic `MCRAWL01`, a big-endian
/// UInt32 version (1), a big-endian UInt64 JSON length and compact UTF-8 JSON.
///
/// Only that documented part is written. MCRAW OFX's own carriers also draw a binding marker into the picture;
/// its format is not documented and is left out, so the plug-in binds these by the box and the clip's range.
public enum MCRAWLink {
    public static let userType = Data("MCRAW-LINK-META1".utf8)   // 16 bytes
    public static let magic = Data("MCRAWL01".utf8)               // 8 bytes
    public static let version: UInt32 = 1
    /// The name MCRAW OFX gives a link for `VIDEO.mcraw`.
    public static let suffix = "_MCRAW_LINK.mov"

    /// The JSON's core fields. Names are the documented ones and must not change.
    public struct Metadata: Codable, Equatable, Sendable {
        public var format = "MCRAW-LINK"
        public var version = 1
        public var rawPath: String
        public var rawFileName: String
        public var rawFileSizeBytes: Int64
        public var frameCount: Int
        public var fps: Double
        public var durationSeconds: Double
        public var width: Int
        public var height: Int
        /// Upper case, as in the documented example (`BGGR`).
        public var cfa: String?
        public var blackLevel: [Double]?
        public var whiteLevel: Double?
        /// Left out: MCRAW OFX's `mcl1:` identity hashes samples of the file in a way it does not document, and a
        /// wrong one would be worse than none.
        public var clipIdVersion: Int?
        public var clipId: String?

        public init(rawPath: String, rawFileSizeBytes: Int64, frameCount: Int, fps: Double,
                    width: Int, height: Int, cfa: String?, blackLevel: [Double]?, whiteLevel: Double?) {
            self.rawPath = rawPath
            self.rawFileName = (rawPath as NSString).lastPathComponent
            self.rawFileSizeBytes = rawFileSizeBytes
            self.frameCount = frameCount
            self.fps = fps
            self.durationSeconds = fps > 0 ? Double(frameCount) / fps : 0
            self.width = width
            self.height = height
            self.cfa = cfa?.uppercased()
            self.blackLevel = blackLevel
            self.whiteLevel = whiteLevel
        }
    }

    public enum Failure: Error, CustomStringConvertible {
        case unreadable(String)
        case writer(String)
        public var description: String {
            switch self {
            case .unreadable(let why): return "not an MCRAW container: \(why)"
            case .writer(let why): return why
            }
        }
    }

    // MARK: - The box

    /// The whole box, header included.
    public static func box(for metadata: Metadata) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let json = try encoder.encode(metadata)
        var payload = magic
        payload.append(bigEndian: version)
        payload.append(bigEndian: UInt64(json.count))
        payload.append(json)

        var box = Data()
        box.append(bigEndian: UInt32(1))                                 // size 1: a 64-bit size follows
        box.append(Data("uuid".utf8))
        box.append(bigEndian: UInt64(4 + 4 + 8 + userType.count + payload.count))
        box.append(userType)
        box.append(payload)
        return box
    }

    /// The link metadata in `data` (a whole movie, or its top-level boxes), or nil when it has none.
    public static func read(_ data: Data) -> Metadata? {
        var at = 0
        let end = data.count
        while at + 8 <= end {
            var size = Int(data.bigEndian(UInt32.self, at: at))
            let type = data.subdata(in: at + 4 ..< at + 8)
            var header = 8
            if size == 1 {
                guard at + 16 <= end else { return nil }
                size = Int(data.bigEndian(UInt64.self, at: at + 8))
                header = 16
            } else if size == 0 {
                size = end - at
            }
            guard size >= header, at + size <= end else { return nil }
            if type == Data("uuid".utf8), size >= header + 16 + 8 + 4 + 8,
               data.subdata(in: at + header ..< at + header + 16) == userType {
                let p = at + header + 16
                guard data.subdata(in: p ..< p + 8) == magic,
                      data.bigEndian(UInt32.self, at: p + 8) == version else { return nil }
                let length = Int(data.bigEndian(UInt64.self, at: p + 12))
                let start = p + 20
                guard length >= 0, start + length <= at + size else { return nil }
                return try? JSONDecoder().decode(Metadata.self, from: data.subdata(in: start ..< start + length))
            }
            at += size
        }
        return nil
    }

    /// The link metadata of the movie at `url`. Reads the whole file: links are small.
    public static func read(url: URL) -> Metadata? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return read(data)
    }

    /// Appends the box to the movie at `url` as a top-level box. QuickTime readers skip a box they do not know.
    public static func append(_ metadata: Metadata, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: try box(for: metadata))
    }

    // MARK: - From a container

    /// The metadata for the `.mcraw` at `url`, from its header and first frame. Reads no RAW image data.
    public static func metadata(forRawAt url: URL) throws -> Metadata {
        let container: MCRAWContainer
        do { container = try MCRAWContainer.parse(url: url) } catch { throw Failure.unreadable("\(error)") }
        guard container.frameCount > 0 else { throw Failure.unreadable("it has no frames") }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let first = try container.frameMetadata(index: 0, handle: handle)
        let fps = container.medianFrameRate ?? 30
        return Metadata(rawPath: url.path, rawFileSizeBytes: container.fileSize, frameCount: container.frameCount,
                        fps: fps, width: first?.width ?? 0, height: first?.height ?? 0,
                        cfa: container.string("sensorArrangment") ?? container.string("sensorArrangement"),
                        blackLevel: container.doubleArray("blackLevel")
                            ?? (container.metadata["blackLevel"] as? [Int])?.map(Double.init),
                        whiteLevel: container.double("whiteLevel"))
    }

    // MARK: - The carrier movie

    /// Writes a link movie for `metadata` at `output`: `picture` (a poster, or nil for plain grey) held for the
    /// clip's frame count at its rate, 1280 wide at most and in the RAW's shape, then the box. This is the
    /// "info card" kind of link: nothing of the RAW is decoded to make it.
    public static func writeCarrier(_ metadata: Metadata, picture: URL?, to output: URL, ffmpeg: String) throws {
        let fm = FileManager.default
        let temp = output.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).mov")
        defer { try? fm.removeItem(at: temp) }

        let aspect = metadata.width > 0 && metadata.height > 0 ? Double(metadata.width) / Double(metadata.height) : 4.0 / 3
        let w = min(1280, max(2, metadata.width)) & ~1
        let h = max(2, Int((Double(w) / aspect).rounded()) & ~1)
        let rate = String(format: "%.6f", metadata.fps)
        let source: [String] = picture.map { ["-loop", "1", "-framerate", rate, "-i", $0.path] }
            ?? ["-f", "lavfi", "-i", "color=c=gray:s=\(w)x\(h):r=\(rate)"]
        let args = ["-nostdin", "-hide_banner", "-loglevel", "error", "-y"] + source + [
            "-frames:v", "\(metadata.frameCount)", "-r", rate,
            "-vf", "scale=\(w):\(h):force_original_aspect_ratio=decrease,pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2,format=yuv420p",
            "-c:v", "libx264", "-preset", "veryfast", "-tune", "stillimage", "-crf", "30",
            "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709",
            "-movflags", "+faststart", "-f", "mov", temp.path,
        ]
        Tool.run(ffmpeg, args, timeout: 600)
        guard fm.fileExists(atPath: temp.path), (try? fm.attributesOfItem(atPath: temp.path)[.size] as? Int) ?? 0 > 0 else {
            throw Failure.writer("ffmpeg could not write the link movie")
        }
        try append(metadata, to: temp)
        guard read(url: temp) == metadata else { throw Failure.writer("the link box did not read back") }
        try? fm.removeItem(at: output)
        try fm.moveItem(at: temp, to: output)
    }
}

private extension Data {
    mutating func append<T: FixedWidthInteger>(bigEndian value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }

    func bigEndian<T: FixedWidthInteger>(_: T.Type, at offset: Int) -> T {
        var value: T = 0
        for i in 0 ..< MemoryLayout<T>.size { value = value << 8 | T(self[startIndex + offset + i]) }
        return value
    }
}
