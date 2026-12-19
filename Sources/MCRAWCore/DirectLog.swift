import Foundation

/// What kind of file a catalogue row points at.
public enum MediaKind: String, Sendable, Codable {
    /// MotionCam RAW video: a container of DNG frames, decoded by the engine.
    case mcraw
    /// MotionCam DirectLog: an ordinary movie with the sensor's raw development already baked in.
    case movie
    /// Magic Lantern MLV: Canon raw video, read by the separate `mlvhelper` binary and served to Resolve as
    /// a DNG mount rather than decoded by the RAW engine.
    case mlv
    /// A single photograph (a stock camera's JPEG or HEIC). One picture, no frames, no timeline: never a
    /// movie, never a DNG sequence. Only the stock-camera source writes these rows.
    case still
}

/// MotionCam's DirectLog mode: raw-to-log encoding at capture time.
///
/// The RAW is discarded on the phone, so nothing here can re-develop the image — the colour space and
/// transfer function are permanent, chosen at capture, and the only record of them is the filename: the
/// app appends both tokens, and the container tags are unreliable (measured on the owner's footage: an
/// ARRI Wide Gamut 3 / Log C3 file is tagged `bt709` with `transfer=unknown`, a Panasonic V-Log file is
/// tagged `bt709` outright). Recognition therefore reads the name, and only names that carry MotionCam's
/// own shape qualify — a library also holds hundreds of project proxies and renders as `.mov`, and none of
/// those belong in a shot catalogue.
public enum DirectLog {

    /// The colour space and transfer function a DirectLog file was recorded with, as named by the app.
    public struct Recording: Sendable, Equatable {
        public var colorSpace: String?
        public var transfer: String?
        /// The tokens as they appeared, so the UI can show what the file actually says if the table misses.
        public var spaceToken: String?
        public var transferToken: String?

        public init(colorSpace: String?, transfer: String?, spaceToken: String? = nil, transferToken: String? = nil) {
            self.colorSpace = colorSpace
            self.transfer = transfer
            self.spaceToken = spaceToken
            self.transferToken = transferToken
        }

        /// One short chip for a tile or a row: `AWG3 · C3`, `VLOG · VG`, `BT.709`.
        public var badge: String? {
            switch (colorSpace, transfer) {
            case let (space?, transfer?):
                // "BT.709 · BT.709" says nothing twice.
                return space == transfer ? Self.short(space) : "\(Self.short(space)) · \(Self.short(transfer))"
            case let (space?, nil): return Self.short(space)
            case let (nil, transfer?): return Self.short(transfer)
            case (nil, nil): return nil
            }
        }

        static func short(_ name: String) -> String { names[name] ?? name }

        /// Short forms for the chips, keyed by the full names above.
        static let names: [String: String] = [
            "ARRI Wide Gamut 3": "AWG3",
            "ARRI Wide Gamut 4": "AWG4",
            "ARRI Log C3": "Log C3",
            "ARRI Log C4": "Log C4",
            "Panasonic V-Gamut": "V-Gamut",
            "Panasonic V-Log": "V-Log",
            "Sony S-Gamut3.Cine": "SG3.Cine",
            "Sony S-Gamut3": "SG3",
            "Sony S-Log3": "S-Log3",
            "Blackmagic Wide Gamut": "BMD WG",
            "DaVinci Intermediate": "DI",
            "ACES AP0": "AP0",
            "ACES AP1": "AP1",
            "MCRAW Log": "MCRAW",
            "Cineon": "Cineon",
            "Samsung Log": "Samsung Log",
            "HLG": "HLG",
            "BT.709": "BT.709",
            "BT.2020": "BT.2020",
            "Linear": "Linear",
            "sRGB": "sRGB",
        ]
    }

    /// Colour spaces the app can name, matched as substrings of the filename (the app writes them with
    /// spaces, hyphens and dots in every combination).
    static let spaces: [(token: [String], name: String)] = [
        (["arri wide gamut 4", "arri-wg4", "arri wg4", "awg4"], "ARRI Wide Gamut 4"),
        (["arri wide gamut 3", "arri-wg3", "arri wg3", "awg3"], "ARRI Wide Gamut 3"),
        (["panasonic v-gamut", "panasonic-wg", "panasonic wg", "vgamut", "v-gamut"], "Panasonic V-Gamut"),
        (["s-gamut3.cine", "sgamut3.cine", "sgamut3cine", "sgamut3.cine"], "Sony S-Gamut3.Cine"),
        (["s-gamut3", "sgamut3"], "Sony S-Gamut3"),
        (["blackmagic wide gamut", "bmd wg", "bw3"], "Blackmagic Wide Gamut"),
        (["aces ap0", "ap0"], "ACES AP0"),
        (["aces ap1", "ap1", "acescct", "aces cct"], "ACES AP1"),
        (["bt.2020", "bt2020", "rec.2020"], "BT.2020"),
        (["bt.709", "bt709", "rec.709", "rec709"], "BT.709"),
        (["srgb"], "sRGB"),
    ]

    /// Transfer functions. Checked before the spaces, because the longer names are the transfer's.
    static let transfers: [(token: [String], name: String)] = [
        // Same curve as Apple Log in a wider gamut, so it must not be read as plain Apple Log.
        (["apple log 2", "applelog2", "apple-log2", "apple-log-2"], "Apple Log 2"),
        (["apple log", "applelog", "apple-log"], "Apple Log"),
        (["arri log c4", "logc4", "log c4"], "ARRI Log C4"),
        (["arri log c3", "logc3", "log c3"], "ARRI Log C3"),
        (["panasonic vlog", "v-log", "vlog"], "Panasonic V-Log"),
        (["s-log3", "slog3", "s log3"], "Sony S-Log3"),
        (["davinci intermediate"], "DaVinci Intermediate"),
        (["mcraw log", "mcrawlog"], "MCRAW Log"),
        (["cineon"], "Cineon"),
        (["hlg"], "HLG"),
        (["bt.709", "bt709", "rec.709", "rec709"], "BT.709"),
        (["linear"], "Linear"),
        (["srgb"], "sRGB"),
    ]

    /// Is this one of MotionCam's recordings, going by its name?
    ///
    /// Two shapes are in the wild: `260627_045609_VIDEO_117mm_Panasonic VLOG_Panasonic-WG.mov` (the
    /// Android app) and `NNN-VIDEO_25mm-240307_154720.0.mov` / `20260627_201120_1x_awg3_logC3.mov`
    /// (newer builds and iOS). A bare `.mov` is never enough: project proxies and renders share the drive.
    public static func recognise(filename: String) -> Recording? {
        guard (filename as NSString).pathExtension.lowercased() == "mov" else { return nil }
        let name = (filename as NSString).deletingPathExtension
        let lower = name.lowercased()

        guard motionCamShaped(lower) else { return nil }

        let transfer = firstMatch(in: lower, table: transfers)
        let space = firstMatch(in: lower, table: spaces)
        // The name has to say something about colour, or this is just a mov with a timestamp.
        guard transfer != nil || space != nil else { return nil }
        return Recording(colorSpace: space?.name, transfer: transfer?.name,
                         spaceToken: space?.token, transferToken: transfer?.token)
    }

    /// `260627_045609_…`, `20260627_201120_…`, `050-VIDEO_25mm-…`: MotionCam puts a capture stamp first.
    static func motionCamShaped(_ lower: String) -> Bool {
        let stamp = try? NSRegularExpression(pattern: #"^\d{6,8}_\d{6}[_-]"#)
        let range = NSRange(lower.startIndex..., in: lower)
        if stamp?.firstMatch(in: lower, range: range) != nil { return true }
        if lower.range(of: #"^\d{2,4}-(video|photo)_"#, options: .regularExpression) != nil { return true }
        return false
    }

    static func firstMatch(in lower: String, table: [(token: [String], name: String)]) -> (name: String, token: String)? {
        for entry in table {
            for token in entry.token where lower.contains(token) {
                return (entry.name, token)
            }
        }
        return nil
    }

    /// What `ffprobe` says about the file. ffprobe rather than AVFoundation because the app already knows
    /// how to find it, and because it reports the stream tags AVFoundation hides.
    public struct Facts: Sendable {
        public var codec: String?
        public var width: Int
        public var height: Int
        public var fps: Double?
        public var frames: Int
        public var durationS: Double?
        public var audioRate: Int?
        public var audioChannels: Int?
        /// The file's own tags, which are frequently wrong but worth keeping for a tie-breaker.
        public var taggedSpace: String?
        public var taggedTransfer: String?
        /// Degrees clockwise that the display needs. A phone-held-portrait movie is stored landscape with
        /// a display matrix saying "rotate me"; without this the poster and the player both show it sideways.
        public var rotation: Int
        /// The container's metadata, which the Blackmagic Camera app fills in and others mostly do not.
        public var tags: [String: String] = [:]
    }

    public static func probe(url: URL) throws -> Facts {
        let out = Tool.run(Tool.locate("ffprobe"),
                           ["-v", "error", "-print_format", "json", "-show_streams", "-show_format", url.path],
                           timeout: 30)
        guard let data = out.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let streams = json["streams"] as? [[String: Any]] else {
            throw Err.probe(url.lastPathComponent)
        }
        guard let video = streams.first(where: { ($0["codec_type"] as? String) == "video" }) else {
            throw Err.noVideo(url.lastPathComponent)
        }
        // ffprobe writes `nb_frames` and `sample_rate` as strings. Reading only numbers fell back to duration ×
        // rate, which counts frames that are not there when the sound outlasts the picture.
        func n(_ v: Any?) -> Int? { (v as? NSNumber)?.intValue ?? (v as? String).flatMap { Int($0) } }
        let format = json["format"] as? [String: Any] ?? [:]
        let audio = streams.first { ($0["codec_type"] as? String) == "audio" }
        let tags = (format["tags"] as? [String: Any] ?? [:]).compactMapValues { $0 as? String }
        var fps = rate(video["avg_frame_rate"] as? String) ?? rate(video["r_frame_rate"] as? String)
        // The Blackmagic app ends a clip with one short frame, which pulls the average off the true rate
        // (24.033 for a clip shot at 24). Its timecode track states the rate it shot at.
        if BlackmagicCamera.isRecording(tags: tags), let average = fps,
           let timecode = streams.first(where: { ($0["codec_tag_string"] as? String) == "tmcd" }),
           let stated = rate(timecode["avg_frame_rate"] as? String), stated > 0, abs(stated - average) / stated < 0.02 {
            fps = stated
        }
        let duration = (format["duration"] as? NSString)?.doubleValue
            ?? (video["duration"] as? NSString)?.doubleValue
        // HEVC in QuickTime usually carries no frame count; duration × rate is the honest fallback, and a
        // row with 0 frames would draw an empty timeline.
        var frames = n(video["nb_frames"]) ?? 0
        if frames == 0, let duration, let fps, fps > 0 { frames = Int((duration * fps).rounded()) }

        return Facts(
            codec: video["codec_name"] as? String,
            width: n(video["width"]) ?? 0,
            height: n(video["height"]) ?? 0,
            fps: fps,
            frames: frames,
            durationS: duration,
            audioRate: n(audio?["sample_rate"]),
            audioChannels: n(audio?["channels"]),
            taggedSpace: video["color_primaries"] as? String,
            taggedTransfer: video["color_transfer"] as? String,
            rotation: displayRotation(video),
            tags: tags
        )
    }

    /// The Display Matrix side data, where a phone's portrait recording hides its orientation. ffprobe
    /// reports counter-clockwise degrees, so -90 becomes 270 after a clockwise reading.
    static func displayRotation(_ video: [String: Any]) -> Int {
        guard let side = video["side_data_list"] as? [[String: Any]] else { return 0 }
        for entry in side {
            guard (entry["side_data_type"] as? String) == "Display Matrix" else { continue }
            guard let raw = (entry["rotation"] as? NSNumber)?.intValue else { continue }
            let clockwise = ((-raw) % 360 + 360) % 360
            return clockwise == 180 ? 180 : (clockwise == 90 ? 90 : (clockwise == 270 ? 270 : 0))
        }
        return 0
    }

    static func rate(_ text: String?) -> Double? {
        guard let text, text != "0/0" else { return nil }
        let parts = text.split(separator: "/")
        if parts.count == 2, let num = Double(parts[0]), let den = Double(parts[1]), den != 0 {
            return num / den
        }
        return Double(text)
    }

    public enum Err: Error, CustomStringConvertible {
        case probe(String)
        case noVideo(String)

        public var description: String {
            switch self {
            case .probe(let f): return "ffprobe could not read \(f)"
            case .noVideo(let f): return "\(f) has no video stream"
            }
        }
    }

    /// Build the catalogue row for a DirectLog file.
    public static func indexOne(url: URL) throws -> Catalog.IndexResult {
        guard let recording = recognise(filename: url.lastPathComponent) else {
            throw Err.probe(url.lastPathComponent)   // not a DirectLog recording; the scanner filters first
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let facts = try probe(url: url)

        var clip = Clip(
            path: url.path,
            // No container fingerprint to share with an .mcraw: a movie is identified by its path, and the
            // duplicates view is about the same recording on two drives, which a re-encode is not.
            fingerprint: "",
            volume: Scanner.volumeName(for: url.path),
            fileSize: size,
            mtime: mtime,
            shotAt: FilenameTimestamp.parse(url.lastPathComponent)?.timeIntervalSince1970,
            containerVersion: 0,
            numFrames: facts.frames,
            durationS: facts.durationS,
            fps: facts.fps,
            width: facts.width,
            height: facts.height,
            hasAudio: (facts.audioChannels ?? 0) > 0,
            audioRate: facts.audioRate,
            audioChannels: facts.audioChannels,
            hasGyro: false,
            hasAccel: false,
            present: true,
            indexedAt: Date().timeIntervalSince1970,
            kind: .movie,
            codec: facts.codec,
            colorSpace: recording.colorSpace ?? facts.taggedSpace,
            transfer: recording.transfer ?? facts.taggedTransfer
        )
        // Newer builds write the phone into the file: make `MotionCam`, model `Apple iPhone XS`.
        if facts.tags["make"] == "MotionCam" { clip.deviceModel = facts.tags["model"] }
        return Catalog.IndexResult(clip: clip, frames: [], rotation: facts.rotation)
    }
}
