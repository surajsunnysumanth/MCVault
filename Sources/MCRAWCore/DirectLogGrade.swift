import Foundation
import SQLite3
import simd

/// Develop for DirectLog: what the grade needs to know about a movie the phone already encoded as log.
///
/// A DirectLog frame is **never re-encoded as Apple Log** on its way into a grade. Apple Log tops out at 12×
/// diffuse white; LogC3 reaches 55× and V-Log 46×, so that step would clip the brightest two stops. The
/// grade's table is indexed by the file's own log values instead, and inside it each value is decoded to
/// scene-linear BT.2020 in double precision, graded there, and encoded for display once.
extension DirectLogCST.Profile {
    private static let toBT2020: [DirectLogCST.Profile: simd_double3x3] = Dictionary(
        uniqueKeysWithValues: allCases.map { p in
            (p, DirectLogCST.simdMatrix(from: p.gamut, to: .rec2020))
        })

    /// The file's linear RGB → linear BT.2020.
    public var matrixToBT2020: simd_double3x3 { Self.toBT2020[self] ?? matrix_identity_double3x3 }

    /// The brightest value the encoding can hold, scene linear (1 = diffuse white).
    public var ceiling: Double { curve.toLinear(1) }

    /// Encoded R'G'B' as stored → scene-linear BT.2020. Not clamped: a saturated colour outside BT.2020 keeps
    /// its negative channel until the display transform decides what to do with it.
    public func sceneLinear(_ v: SIMD3<Double>) -> SIMD3<Double> {
        matrixToBT2020 * SIMD3(curve.toLinear(v.x), curve.toLinear(v.y), curve.toLinear(v.z))
    }

    /// The inverse: scene-linear BT.2020 → the file's encoding.
    public func encoded(_ lin: SIMD3<Double>) -> SIMD3<Double> {
        let c = matrixToBT2020.inverse * lin
        return SIMD3(curve.fromLinear(c.x), curve.fromLinear(c.y), curve.fromLinear(c.z))
    }
}

extension DirectLogCST {
    static func simdMatrix(from: Gamut, to: Gamut) -> simd_double3x3 {
        if from == to { return matrix_identity_double3x3 }
        let m = multiply(inverse(xyz(to.primaries)), xyz(from.primaries))
        return simd_double3x3(rows: m.map { SIMD3($0[0], $0[1], $0[2]) })
    }
}

extension Clip {
    /// The log profile of a DirectLog or Blackmagic Camera recording Develop can grade; nil for everything else,
    /// including a file in an encoding MCVault has no transform for.
    public var logProfile: DirectLogCST.Profile? {
        guard format == .directLog || format == .blackmagic else { return nil }
        return DirectLogCST.profile(filename: (path as NSString).lastPathComponent,
                                    colorSpace: colorSpace, transfer: transfer)
    }

    /// MotionCam raw, and DirectLog or Blackmagic Camera footage in a known log.
    public var canDevelop: Bool { kind == .mcraw || logProfile != nil }

    /// What a grade is stored under: the recording, not the row, so copies share it and a move keeps it.
    ///
    /// A container has a content fingerprint. A DirectLog movie has none (the duplicates view relies on that),
    /// so its name and exact size stand in: MotionCam puts the capture time in the name, and a copy changes
    /// neither. Empty for a clip that cannot be graded.
    public var gradeKey: String {
        switch format {
        case .mcraw, .mcrawMovie: return fingerprint
        case .directLog: return fileSize > 0 ? "directlog-\((path as NSString).lastPathComponent)-\(fileSize)" : ""
        case .blackmagic: return fileSize > 0 ? "blackmagic-\((path as NSString).lastPathComponent)-\(fileSize)" : ""
        default: return ""
        }
    }
}

extension Catalog {
    /// Clockwise degrees a player turns this clip by. The catalogue's value, which holds a movie's own display
    /// matrix from indexing and any turn made by hand. Rows indexed before movies recorded theirs say 0 with
    /// no correction: for those the file is asked.
    public func playbackRotation(for clip: Clip) -> Int {
        let stored = (try? appliedRotation(for: clip.id)) ?? 0
        guard clip.kind == .movie, stored == 0, ((try? rotationOverride(for: clip.id)) ?? nil) == nil else { return stored }
        return MovieDecode.rotation(path: clip.path)
    }

    func rotationOverride(for clipId: Int64) throws -> Int? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT rotation_override FROM clips WHERE id = ?", -1, &st, nil) == SQLITE_OK
        else { throw Err.prepare("rotation override") }
        defer { sqlite3_finalize(st) }
        sqlite3_bind_int64(st, 1, clipId)
        guard sqlite3_step(st) == SQLITE_ROW, sqlite3_column_type(st, 0) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int(st, 0))
    }
}

extension ResolvedLook {
    /// A DirectLog clip without a grade: the same conversion the library and the phone preview show.
    public static func directLog(_ profile: DirectLogCST.Profile) -> ResolvedLook? {
        DirectLogCST.cubeURL(for: profile).map {
            ResolvedLook(source: .user(id: "directlog-\(profile.rawValue)", cube: $0), name: profile.displayName)
        }
    }

    /// The log picture as recorded (Apple Log for raw, a movie's own log): a table that changes nothing.
    public static func flatLog() -> ResolvedLook? {
        let url = VaultPaths.luts.appendingPathComponent("flat.cube")
        if !FileManager.default.fileExists(atPath: url.path) {
            let nodes: [Float] = (0 ..< 8).flatMap { i in [Float(i & 1), Float(i >> 1 & 1), Float(i >> 2), 0] }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? CubeFile(size: 2, values: nodes).text().write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
        }
        return ResolvedLook(source: .user(id: "flat-log", cube: url), name: "Log")
    }
}

/// DirectLog frames for the renderer: ffmpeg decodes the movie to three 16-bit planes (G, B, R), full range,
/// in the file's own log encoding. ffmpeg rather than AVFoundation because MotionCam also records CineForm
/// and APV, which AVFoundation cannot read.
public enum MovieDecode {
    /// swscale's 16-bit RGB puts video white on 255 << 8 rather than 65535 (measured: ratio 0.99615 on every
    /// channel, level and matrix). The renderer divides it back out, so log values are exact.
    public static let whiteCode = 65280.0

    /// Frames from `startFrame`, `width`×`height` in the stored (unrotated) orientation, at a constant `fps`
    /// so frame `n` is at `n / fps`, where the sound expects it. `count` 0 is "to the end".
    public static func frameArguments(path: String, width: Int, height: Int, fps: Double,
                                      startFrame: Int = 0, count: Int = 0) -> [String] {
        let rate = fps > 1 ? fps : 24
        var a = ["-nostdin", "-v", "error", "-noautorotate"]
        // A hair before the frame: input seeking drops every frame earlier than this time.
        if startFrame > 0 { a += ["-ss", String(format: "%.6f", (Double(startFrame) - 0.1) / rate)] }
        a += ["-i", path, "-map", "0:v:0", "-an",
              "-vf", "scale=\(width):\(height):flags=bicubic+accurate_rnd+full_chroma_int+full_chroma_inp:threads=8,format=gbrp16le",
              "-fps_mode", "cfr", "-r", String(format: "%.6f", rate)]
        if count > 0 { a += ["-frames:v", "\(count)"] }
        return a + ["-f", "rawvideo", "pipe:1"]
    }

    /// The clip's sound as a WAV, padded so its first sample is at the picture's first frame.
    /// `part`: only these seconds of it.
    static func soundArguments(path: String, bits: Int, stereo: Bool, part: ClosedRange<Double>? = nil, to output: String) -> [String] {
        ["-nostdin", "-v", "error", "-y", "-i", path, "-map", "0:a:0", "-vn", "-af", "aresample=first_pts=0" + (part.map { String(format: ",atrim=start=%.6f:end=%.6f,asetpts=PTS-STARTPTS", $0.lowerBound, $0.upperBound) } ?? "")]
            + (stereo ? ["-ac", "2"] : []) + ["-c:a", bits == 24 ? "pcm_s24le" : "pcm_s16le", "-f", "wav", output]
    }

    /// Writes the sound to `url`; false when the clip has none.
    static func extractSound(path: String, bits: Int, stereo: Bool = false, part: ClosedRange<Double>? = nil, to url: URL) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
        p.arguments = soundArguments(path: path, bits: bits, stereo: stereo, part: part, to: url.path)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        return p.terminationStatus == 0 && size > 44
    }

    /// Clockwise degrees from the file's display matrix.
    public static func rotation(path: String) -> Int {
        (try? DirectLog.probe(url: URL(fileURLWithPath: path)))?.rotation ?? 0
    }
}
