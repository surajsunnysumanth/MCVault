import Foundation

/// A MOV made by MotionCam's own MCRAW OFX app for its plug-in in DaVinci Resolve. Either
///
/// - a **link**, `VIDEO_MCRAW_LINK.mov`: a preview that names the `.mcraw` it stands for, or
/// - a **container**, `VIDEO_MCRAW.mov`: the same preview with the whole original `.mcraw` inside it.
///
/// Both end in the documented `MCRAW-LINK-META1` box. A container adds a `MCRAWRAWPAYLOAD1` box saying where the
/// RAW starts and how long it is; the bytes there are the original file, unchanged. MCVault cannot write either
/// kind (the plug-in finds its clip by a code in the picture whose check bits are not documented), so it reads them.
public struct MotionCamMovie: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable { case link, container }

    public let path: String
    public let kind: Kind
    public let frameCount: Int
    /// Where the original `.mcraw` sits in a container. Nil for a link.
    public let payload: Range<Int64>?
    /// The `.mcraw` it was made from, as it was then: where it lay and how large it was.
    public let rawPath: String?
    public let rawBytes: Int64?

    public init(path: String, kind: Kind, frameCount: Int, payload: Range<Int64>?, rawPath: String? = nil, rawBytes: Int64? = nil) {
        self.path = path; self.kind = kind; self.frameCount = frameCount; self.payload = payload
        self.rawPath = rawPath; self.rawBytes = rawBytes
    }

    /// Name endings, a container's first: with both beside a clip, the one that needs no other file is used.
    static let containerSuffix = "_MCRAW.mov"
    /// The last three are names earlier versions of the app gave links; it still reads them.
    static let linkSuffixes = ["_MCRAW_LINK.mov", "_MCRAW_CARRIER.mov", "_MCRAW_BRIDGE.mov", "_BRIDGE.mov"]
    static let suffixes = [containerSuffix] + linkSuffixes

    /// `VIDEO` for `VIDEO_MCRAW.mov` or `VIDEO_MCRAW_LINK.mov`; nil for any other name.
    public static func rawStem(filename: String) -> String? {
        for suffix in suffixes where filename.count > suffix.count
            && filename.lowercased().hasSuffix(suffix.lowercased()) {
            return String(filename.dropLast(suffix.count))
        }
        return nil
    }

    /// The movie at `url`, or nil when it is not one of MotionCam's or is still being written.
    /// Reads box headers and the two small boxes at the end, never the picture or the RAW.
    public static func read(url: URL) -> MotionCamMovie? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let end = try? fh.seekToEnd() else { return nil }
        var at: UInt64 = 0
        var made: (frames: Int, rawPath: String?, rawBytes: Int64?)?
        var payload: Range<Int64>?
        while at + 8 <= end {
            guard (try? fh.seek(toOffset: at)) != nil, let head = try? fh.read(upToCount: 32), head.count >= 8
            else { return nil }
            var size = big(head, 0, 4), header: UInt64 = 8
            if size == 1 {
                guard head.count >= 16 else { return nil }
                size = big(head, 8, 8); header = 16
            } else if size == 0 { size = end - at }
            guard size >= header, size <= end - at else { return nil }   // cut short: still being written
            if head[4 ..< 8].elementsEqual("uuid".utf8), size >= header + 16, size < 16 << 20 {
                guard (try? fh.seek(toOffset: at + header)) != nil,
                      let body = try? fh.read(upToCount: Int(size - header)), body.count == Int(size - header)
                else { return nil }
                let type = body.prefix(16), rest = Data(body.dropFirst(16))
                if type.elementsEqual("MCRAW-LINK-META1".utf8) {
                    made = facts(in: rest)
                } else if type.elementsEqual("MCRAWRAWPAYLOAD1".utf8), rest.count >= 28,
                          rest.prefix(8).elementsEqual("MCRAWP01".utf8), big(rest, 8, 4) == 2 {
                    let start = big(rest, 12, 8), length = big(rest, 20, 8)
                    guard length > 0, start < end, length <= end - start else { return nil }
                    payload = Int64(start) ..< Int64(start + length)
                }
            }
            at += size
        }
        guard let made else { return nil }
        let named = url.lastPathComponent.lowercased().hasSuffix(containerSuffix.lowercased())
        // A file named as a container without its RAW is not finished (or not whole). It is not a link either.
        guard payload != nil || !named else { return nil }
        return MotionCamMovie(path: url.path, kind: payload == nil ? .link : .container,
                              frameCount: made.frames, payload: payload, rawPath: made.rawPath, rawBytes: made.rawBytes)
    }

    /// `MCRAWL01`, version, length, JSON.
    private static func facts(in box: Data) -> (frames: Int, rawPath: String?, rawBytes: Int64?)? {
        guard box.count >= 20, box.prefix(8).elementsEqual("MCRAWL01".utf8), big(box, 8, 4) == 1 else { return nil }
        let length = big(box, 12, 8)
        guard length <= UInt64(box.count - 20),
              let json = try? JSONSerialization.jsonObject(with: box.subdata(in: 20 ..< 20 + Int(length))) as? [String: Any],
              json["format"] as? String == "MCRAW-LINK", let n = json["frameCount"] as? Int, n > 0 else { return nil }
        return (n, json["rawPath"] as? String, (json["rawFileSizeBytes"] as? NSNumber)?.int64Value)
    }

    private static func big(_ d: Data, _ at: Int, _ n: Int) -> UInt64 {
        d[(d.startIndex + at) ..< (d.startIndex + at + n)].reduce(0) { $0 << 8 | UInt64($1) }
    }

    /// The MotionCam movie beside each of these RAW files, by the RAW's path. A RAW that is itself inside a
    /// container has that one. Lists each folder once and
    /// reads only the ends of files whose names match.
    public static func companions(ofRaw paths: [String]) -> [String: MotionCamMovie] {
        var found: [String: MotionCamMovie] = [:]
        for (folder, raws) in Dictionary(grouping: paths, by: { ($0 as NSString).deletingLastPathComponent }) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
            var byStem: [String: [String]] = [:]
            for name in names where !name.hasPrefix(".") {
                if let stem = rawStem(filename: name) { byStem[stem.lowercased(), default: []].append(name) }
            }
            guard !byStem.isEmpty else { continue }
            for raw in raws {
                if rawStem(filename: (raw as NSString).lastPathComponent) != nil {
                    found[raw] = read(url: URL(fileURLWithPath: raw)).flatMap { $0.kind == .container ? $0 : nil }
                    continue
                }
                let stem = ((raw as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                let movies = (byStem[stem] ?? []).sorted().compactMap {
                    read(url: URL(fileURLWithPath: folder).appendingPathComponent($0))
                }
                found[raw] = movies.first { $0.kind == .container } ?? movies.first
            }
        }
        return found
    }

    /// Every finished link and container beside each of these `.mcraw` files, by the RAW's path. Lists each folder once.
    static func all(besideRaw paths: [String]) -> [String: [MotionCamMovie]] {
        var found: [String: [MotionCamMovie]] = [:]
        let raws = paths.filter { ($0 as NSString).pathExtension.lowercased() == "mcraw" }
        for (folder, raws) in Dictionary(grouping: raws, by: { ($0 as NSString).deletingLastPathComponent }) {
            var byStem: [String: [String]] = [:]
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where !name.hasPrefix(".") {
                if let stem = rawStem(filename: name) { byStem[stem.lowercased(), default: []].append(name) }
            }
            for raw in raws {
                let stem = ((raw as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased()
                let movies = (byStem[stem] ?? []).sorted().compactMap {
                    read(url: URL(fileURLWithPath: folder).appendingPathComponent($0))
                }
                if !movies.isEmpty { found[raw] = movies }
            }
        }
        return found
    }

    /// Whether the `.mcraw` this movie was made from is beside it. The RAW is then the clip, and the movie is
    /// one way to send it; without it a container is the only copy and is catalogued itself.
    static func hasRawBeside(_ url: URL) -> Bool {
        guard let stem = rawStem(filename: url.lastPathComponent) else { return false }
        return FileManager.default.fileExists(
            atPath: url.deletingLastPathComponent().appendingPathComponent(stem + ".mcraw").path)
    }

    /// Whether the plug-in is installed where Resolve looks for it.
    public static var pluginInstalled: Bool {
        pretendInstalled ?? FileManager.default.fileExists(atPath: plugin.path)
    }
    public static var pluginVersion: String? { pluginInstalled ? PlugInFile.version(of: plugin) : nil }
    static let plugin = URL(fileURLWithPath: "/Library/OFX/Plugins/MCRAWLoader.ofx.bundle")
    /// Snapshots and tests: shown instead of what is on this Mac.
    nonisolated(unsafe) public static var pretendInstalled: Bool?
}
