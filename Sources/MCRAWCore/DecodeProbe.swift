import Foundation

/// Ask the decoder engine what it actually makes of a clip's raw payload.
///
/// Two facts in the engine's own metadata expose a clip it cannot decode faithfully: the payload's row
/// strides (a source buffer wider than the visible frame) and a geometry verdict of
/// `IncompleteFinalFourRowGroup`, where the last group of four rows is short and the engine falls back to a
/// guessed extraction. Those clips still produce a picture — a sheared one — which is worse than no picture,
/// because it is silently wrong during culling.
public enum DecodeProbe {
    public struct Geometry: Sendable {
        public var visibleWidth: Int
        public var visibleHeight: Int
        public var decodedWidth: Int
        public var decodedHeight: Int
        public var rowStride: Int?
        public var reason: String?
        public var validated: Bool
    }

    /// Run the engine once and read its geometry. Returns nil when the engine cannot answer at all.
    public static func geometry(of path: String, engine: String, timeout: TimeInterval = 90) -> Geometry? {
        let out = run(engine, ["pipe", "--metadata", path], timeout: timeout)
        guard let data = out.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let identity = root["source_payload_geometry_identity"] as? [String: Any] ?? [:]
        let resolved = root["resolved_output_geometry"] as? [String: Any] ?? [:]
        let strides = (identity["row_strides"] as? [Any])?.compactMap { value -> Int? in
            if let n = value as? Int { return n }
            if let s = value as? String { return Int(s) }
            return nil
        }
        func int(_ key: String, _ source: [String: Any]) -> Int? { (source[key] as? NSNumber)?.intValue }
        return Geometry(
            visibleWidth: int("visible_width", identity) ?? 0,
            visibleHeight: int("visible_height", identity) ?? 0,
            decodedWidth: int("frame_width", root) ?? 0,
            decodedHeight: int("frame_height", root) ?? 0,
            rowStride: strides?.first,
            reason: resolved["reason"] as? String,
            validated: (resolved["pixel_decode_validated"] as? Bool) ?? false)
    }

    /// The note for a clip, or nil when the decode is faithful.
    ///
    /// Only a **shorter** frame is a fault. A source buffer wider than the frame is ordinary for binned
    /// capture (2040 px frames in a 4080 px buffer decode perfectly, `bytes_per_frame` matching exactly), and
    /// the engine's `pixel_decode_validated` flag is false for most clips that are fine — flagging on either
    /// would have labelled 73 clips when 19 are wrong.
    public static func note(for path: String, engine: String, timeout: TimeInterval = 90) -> DecodeNote? {
        guard let g = geometry(of: path, engine: engine, timeout: timeout) else { return nil }
        let shortBy = g.visibleHeight - g.decodedHeight
        let narrowBy = g.visibleWidth - g.decodedWidth
        guard shortBy > 0 || narrowBy > 0 else { return nil }

        // Short enough for a ledger row and a tile badge; the sentence goes in `detail`.
        var summary: String
        if shortBy > 0 {
            summary = shortBy == 1 ? "1 row short" : "\(shortBy) rows short"
        } else {
            summary = narrowBy == 1 ? "1 column narrow" : "\(narrowBy) columns narrow"
        }
        var detail = "Recorded \(g.visibleWidth)×\(g.visibleHeight), decoded \(g.decodedWidth)×\(g.decodedHeight)"
        if let stride = g.rowStride, stride != g.visibleWidth {
            detail += "; source rows are \(stride) px for a \(g.visibleWidth) px frame"
        }
        if let reason = g.reason { detail += "; engine verdict: \(reason)" }
        if !g.validated { detail += "; the engine marks the decode unverified" }
        return DecodeNote(summary: summary, detail: detail)
    }

    /// The engine's banner goes to stderr and its JSON to stdout, so they are separated here: merging them
    /// (as the shared tool runner does) would make the JSON unparsable.
    ///
    /// Output lands in a regular file and is read from there — a pipe read is the one call that can block for
    /// ever if the engine wedges, and this runs from the app.
    private static func run(_ exe: String, _ args: [String], timeout: TimeInterval) -> String {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-probe-\(UUID().uuidString).json")
        guard FileManager.default.createFile(atPath: tmp.path, contents: nil),
              let out = try? FileHandle(forWritingTo: tmp) else { return "" }
        defer { try? out.close(); try? FileManager.default.removeItem(at: tmp) }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }

        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning, Date() < deadline { usleep(50_000) }
        if p.isRunning {
            p.terminate()
            let grace = Date().addingTimeInterval(1)
            while p.isRunning, Date() < grace { usleep(50_000) }
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
        try? out.synchronize()
        let data = (try? Data(contentsOf: tmp)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }
}
