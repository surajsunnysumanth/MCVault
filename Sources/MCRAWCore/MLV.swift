import CoreGraphics
import Foundation
import ImageIO

/// Magic Lantern MLV, read through `mlvhelper`.
///
/// The helper is a separate GPL-3 binary — MCVault never links it, exactly as it never links the RAW engine.
/// It reports one JSON object per clip; this turns that into the same `Clip` row the RAW path uses, so
/// culling, folders, annotations, moves and copies all apply unchanged.
public enum MLV {

    public enum Err: LocalizedError {
        case helperMissing, needsFuseT
        case unreadable(String)
        case helperFailed(String)

        public var errorDescription: String? {
            switch self {
            case .helperMissing:
                return "The MLV helper isn't installed. Put mlvhelper in ~/Library/Application Support/mcvault/Helpers."
            case .needsFuseT: return Toolkit.needsFuseT
            case let .unreadable(path): return "Can't read \(path)"
            case let .helperFailed(text): return "mlvhelper failed: \(text)"
            }
        }
    }

    /// Where the helper lives. The app bundle ships it in `Contents/Helpers`; a development build finds the
    /// working copy. `MLVHELPER` overrides both.
    public static func helperURL() -> URL? {
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["MLVHELPER"], !env.isEmpty { candidates.append(env) }
        // The bundle ships the helper beside its executable (Contents/Helpers), not in Resources, so the
        // GPL binary sits outside the signed app's resource payload and is found by one path in both builds.
        candidates.append(Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/mlvhelper").path)
        if let res = Bundle.main.resourceURL?.appendingPathComponent("Helpers/mlvhelper").path {
            candidates.append(res)
        }
        if let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            candidates.append(support.appendingPathComponent("mcvault/Helpers/mlvhelper").path)
        }
        candidates.append(NSHomeDirectory() + "/Developer/mlvhelper/mlvhelper")
        candidates.append("/usr/local/bin/mlvhelper")
        for c in candidates where FileManager.default.isExecutableFile(atPath: c) {
            return URL(fileURLWithPath: c)
        }
        return nil
    }

    /// The helper's JSON, field for field. Keys are strings on the wire; `audio.class` needs a mapping
    /// because `class` is a Swift keyword.
    public struct Info: Decodable, Sendable {
        public let path: String
        public let bytes: Int64
        public let video_class: Int
        public let compression: String
        public let guid: String
        public let file_num: Int
        public let file_count: Int
        public let camera: String
        public let frames: Int
        public let frames_header: Int
        public let fps_num: UInt32
        public let fps_den: UInt32
        public let fps: Double
        public let duration_s: Double
        public let width: Int
        public let height: Int
        public let bits: Int
        public let black: Int
        public let white: Int
        public let cfa: String
        public let raw_width: Int
        public let raw_height: Int
        /// RAWC sampling per axis, reported as binning + skipping. `3×1` here is a three-times-wide frame
        /// that Resolve must be told to stretch; the DNG's own DefaultScale is ignored.
        public let binning: [Int]
        public let skipping: [Int]
        /// Mean compressed payload per frame, in bytes.
        public let payload_avg: Double
        public let index_seconds: Double
        public let iso: Int
        public let shutter_us: UInt64
        public let aperture_x100: Int
        public let focal_mm: Int
        public let lens: String
        public let audio: Audio

        public struct Audio: Decodable, Sendable {
            public let audioClass: Int
            public let channels: Int
            public let rate: Int
            public let bits: Int

            enum CodingKeys: String, CodingKey {
                case audioClass = "class"
                case channels, rate, bits
            }
        }
    }

    /// Runs the helper's index over one file. The helper prints a banner on stderr and JSON on stdout, so the
    /// two never have to be split by hand here.
    public static func read(_ url: URL) throws -> Info {
        guard let helper = helperURL() else { throw Err.helperMissing }
        let p = Process()
        p.executableURL = helper
        p.arguments = ["index", "--json", url.path]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let message = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        guard p.terminationStatus == 0, let line = String(data: data, encoding: .utf8)?
            .split(separator: "\n").first(where: { $0.hasPrefix("{") }) else {
            throw Err.helperFailed(message.isEmpty ? "exit \(p.terminationStatus)" : message)
        }
        do {
            return try JSONDecoder().decode(Info.self, from: Data(line.utf8))
        } catch {
            throw Err.unreadable("\(url.lastPathComponent): \(error)")
        }
    }

    /// A poster: ask the helper for one frame as a DNG, then let ImageIO develop and downscale it in one
    /// step. ImageIO is the same development Resolve uses, so the tile matches what the editor will see —
    /// and for MLV that is the only correct decode available on this machine (ffmpeg's DNG path is wrong).
    public static func renderPoster(path: String, frame: Int, to url: URL, maxWidth: Int = 960) -> Bool {
        guard let helper = helperURL() else { return false }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("mlvposter-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let p = Process()
        p.executableURL = helper
        p.arguments = ["dng", path, "--out", tmp.path, "--frames", String(frame), "-t", "1", "--force"]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return false }

        guard let file = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil))?
            .first(where: { $0.pathExtension.lowercased() == "dng" }),
              let src = CGImageSourceCreateWithURL(file as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return false }

        // MLV stores anamorphic frames: 792×1736 at 3×1 sampling is a 2376×1736 picture. The DNG's
        // DefaultScale is ignored by every reader we use, so the poster has to stretch here or the tile
        // shows a narrow, squeezed subject.
        let info = try? read(URL(fileURLWithPath: path))
        var sx = 1, sy = 1
        if let info, info.binning.count == 2, info.skipping.count == 2 {
            sx = max(1, info.binning[0] + info.skipping[0])
            sy = max(1, info.binning[1] + info.skipping[1])
        }
        let zoomX = sx > sy ? Double(sx) / Double(sy) : 1
        let zoomY = sy > sx ? Double(sy) / Double(sx) : 1
        let outW = Int((Double(full.width) * zoomX).rounded())
        let outH = Int((Double(full.height) * zoomY).rounded())
        let scale = min(1, Double(maxWidth) / Double(max(outW, outH)))
        let w = max(1, Int((Double(outW) * scale).rounded()))
        let h = max(1, Int((Double(outH) * scale).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(full, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let image = ctx.makeImage() else { return false }

        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil) else {
            return false
        }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    /// One clip as a catalogue row. No frame rows: MLV frames are served by a mount on demand, so there is
    /// nothing to seek to in the file the way the RAW container needs.
    public static func indexOne(url: URL) throws -> Catalog.IndexResult {
        let info = try read(url)
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        // RAWC sampling is binning + skipping per axis, the same sum the DNG packer applies. Missing or
        // short arrays stay nil: a guessed 1×1 would be a claim the header did not make.
        let sampleX = info.binning.count == 2 && info.skipping.count == 2
            ? info.binning[0] + info.skipping[0] : nil
        let sampleY = info.binning.count == 2 && info.skipping.count == 2
            ? info.binning[1] + info.skipping[1] : nil

        let clip = Clip(
            path: url.path,
            fingerprint: "mlv-\(info.guid)-\(info.file_num)",
            volume: Scanner.volumeName(for: url.path),
            fileSize: info.bytes,
            mtime: mtime,
            // Magic Lantern names carry no timestamp (`M04-0029`), and the container carries no capture
            // date either. The file date is the only honest date available; leaving it nil put every MLV
            // outside the library's date sorts and calendar.
            shotAt: FilenameTimestamp.parse(url.lastPathComponent)?.timeIntervalSince1970 ?? mtime,
            containerVersion: 0,
            numFrames: info.frames,
            durationS: info.duration_s,
            fps: info.fps,
            width: info.width,
            height: info.height,
            iso: info.iso > 0 ? info.iso : nil,
            lensMM: info.focal_mm > 0 ? Double(info.focal_mm) : nil,
            aperture: info.aperture_x100 > 0 ? Double(info.aperture_x100) / 100 : nil,
            exposureNs: info.shutter_us > 0 ? Double(info.shutter_us) * 1000 : nil,
            focusDistance: nil,
            isBinned: nil,
            cfa: info.cfa,
            orientation: nil,
            deviceModel: info.camera.isEmpty ? nil : info.camera,
            cameraId: nil,
            appVersion: nil,
            captureMode: info.compression,
            hasAudio: info.audio.audioClass == 1 && info.audio.rate > 0,
            audioRate: info.audio.rate > 0 ? info.audio.rate : nil,
            audioChannels: info.audio.channels > 0 ? info.audio.channels : nil,
            hasGyro: false,
            hasAccel: false,
            gpsLat: nil,
            gpsLon: nil,
            gpsAlt: nil,
            numSegments: nil,
            present: true,
            indexedAt: Date().timeIntervalSince1970,
            kind: .mlv,
            codec: "MLV · \(info.compression)",
            sampleX: sampleX,
            sampleY: sampleY,
            frameBytes: info.payload_avg > 0 ? Int64(info.payload_avg) : nil
        )
        return Catalog.IndexResult(clip: clip, frames: [])
    }
}
