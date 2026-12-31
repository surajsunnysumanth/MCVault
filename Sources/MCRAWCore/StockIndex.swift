import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Which source made a catalogue row's file.
public enum MediaOrigin: String, Sendable, Codable, CaseIterable {
    /// MotionCam's own recordings (MCRAW, DirectLog) and the MLV the library also holds. Every row written
    /// before origins existed is this.
    case motionCam = "motioncam"
    /// The phone's own camera app (Samsung Camera, Pixel Camera, …), copied from the phone page's stock source.
    case stockCamera = "stock"
    /// Blackmagic Design's Camera app for phones.
    case blackmagicCamera = "blackmagic"
    /// A MotionCam RAW recording inside a MOV, made by the MCRAW OFX app (see `MotionCamMovie`).
    case mcrawMovie = "mcrawmov"
}

/// What a row is, for labels and the Media facet: kind and origin together, so a stock movie is never filed
/// under DirectLog and a still is never counted as a clip with frames.
public enum MediaFormat: String, Sendable, CaseIterable {
    case mcraw, mcrawMovie, directLog, blackmagic, mlv, stockMovie, still
}

extension Clip {
    public var isStock: Bool { origin == .stockCamera }

    public var format: MediaFormat {
        switch kind {
        case .mcraw: return origin == .mcrawMovie ? .mcrawMovie : .mcraw
        case .mlv: return .mlv
        case .still: return .still
        case .movie:
            switch origin {
            case .stockCamera: return .stockMovie
            case .blackmagicCamera: return .blackmagic
            case .motionCam, .mcrawMovie: return .directLog
            }
        }
    }

    /// A container of raw sensor frames: the only rows that can be mounted, exported as a DNG still, baked
    /// into a "matches the raw" proxy or sent to Resolve as a DNG sequence.
    public var hasRawFrames: Bool { kind == .mcraw || kind == .mlv }

    /// Frames for a sum ("3 clips · 412 fr"): a still's single picture is not a frame of video and adds none.
    public var videoFrames: Int { kind == .still ? 0 : numFrames }

    /// The stock camera app that wrote the file, as the UI names it; nil for MotionCam rows.
    public var stockOwnerLabel: String? { isStock ? StockCamera.ownerLabel(sourceApp) : nil }
}

// MARK: - Cataloguing copied stock media

extension StockCamera {

    /// Extensions a stock camera writes, by what they are. Only consulted for files the stock marker vouches
    /// for (or the legacy `Stock/<day>/` folder); an ordinary scan never looks at them.
    static let stillExtensions: Set<String> = ["jpg", "jpeg", "heic", "heif", "png", "webp", "dng"]
    static let movieExtensions: Set<String> = ["mp4", "mov", "3gp", "m4v", "mkv", "webm"]

    /// `.still` for a photograph, `.movie` for a video, nil for anything else.
    public static func mediaKind(forExtension ext: String) -> MediaKind? {
        let e = ext.lowercased()
        if stillExtensions.contains(e) { return .still }
        if movieExtensions.contains(e) { return .movie }
        return nil
    }

    /// Is `path` a file `copy` put where it is? True when its own folder's stock marker lists it at its current
    /// size — `<destination>/<yyyyMMdd>/<name>`, a day's project folder, or `<destination>/Undated/<name>` —
    /// or when it sits directly in the legacy `…/Stock/<yyyyMMdd|Undated>/` folder earlier builds wrote.
    ///
    /// The ordinary day folder alone is not enough: MotionCam clips (and anything else) live there too, and
    /// a photo someone dropped beside them is not the phone camera's just because of where it is.
    public static func isStockPath(_ path: String) -> Bool {
        isLegacyStockPath(path) || Marker.item(forFile: path) != nil
    }

    /// `…/Stock/<yyyyMMdd>/<name>` or `…/Stock/Undated/<name>`: where Phase A/B copies landed.
    public static func isLegacyStockPath(_ path: String) -> Bool {
        let parts = (path as NSString).standardizingPath.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 3 else { return false }
        let stock = parts[parts.count - 3], day = parts[parts.count - 2]
        guard stock == Substring(legacyFolderName) else { return false }
        if day == Substring(undatedFolder) { return true }
        return day.count == 8 && day.allSatisfy(\.isNumber)
    }

    public enum IndexError: Error, CustomStringConvertible, Equatable {
        /// Neither listed by a stock marker nor handed over by the copy that made it: a stock row is only made
        /// for a file the stock source put there.
        case notStockPath(String)
        case unsupported(String)
        case unreadable(String)

        public var description: String {
            switch self {
            case .notStockPath(let p): return "\((p as NSString).lastPathComponent) was not copied by the Stock camera source, so it is not catalogued as stock camera media"
            case .unsupported(let p): return "\((p as NSString).lastPathComponent) is not a photo or video the stock source copies"
            case .unreadable(let p): return "\((p as NSString).lastPathComponent) could not be read as a photo or video"
            }
        }
    }

    /// What AVFoundation (or, failing that, ffprobe) says about a stock movie.
    public struct MovieFacts: Sendable, Equatable {
        public var codec: String?
        public var width: Int
        public var height: Int
        public var fps: Double?
        public var frames: Int
        public var durationS: Double?
        public var audioRate: Int?
        public var audioChannels: Int?
        /// Degrees clockwise the display needs (the track's preferred transform).
        public var rotation: Int
    }

    /// A stock camera writes H.264/HEVC MP4, which AVFoundation reads without ffmpeg; ffprobe is the fallback
    /// for anything it will not open. nil when neither can read a video track.
    public static func movieFacts(url: URL) -> MovieFacts? {
        let asset = AVURLAsset(url: url)
        if let track = asset.tracks(withMediaType: .video).first {
            let size = track.naturalSize
            let t = track.preferredTransform
            let degrees = Int((atan2(Double(t.b), Double(t.a)) * 180 / .pi).rounded())
            let rotation = ((degrees % 360) + 360) % 360
            let duration = CMTimeGetSeconds(asset.duration)
            let seconds: Double? = duration.isFinite && duration > 0 ? duration : nil
            // `nominalFrameRate` is a Float: 30 arrives as 29.999998. A thousandth keeps 29.97 and 23.976 exact.
            let rate = (Double(track.nominalFrameRate) * 1000).rounded() / 1000
            let fps: Double? = rate > 0 ? rate : nil
            var frames = 0
            if let seconds, let fps { frames = Int((seconds * fps).rounded()) }
            var codec: String?
            if let desc = track.formatDescriptions.first {
                codec = codecName(CMFormatDescriptionGetMediaSubType(desc as! CMFormatDescription))
            }
            var audioRate: Int?, audioChannels: Int?
            if let audio = asset.tracks(withMediaType: .audio).first, let desc = audio.formatDescriptions.first,
               let basic = CMAudioFormatDescriptionGetStreamBasicDescription(desc as! CMAudioFormatDescription)?.pointee {
                audioRate = basic.mSampleRate > 0 ? Int(basic.mSampleRate) : nil
                audioChannels = basic.mChannelsPerFrame > 0 ? Int(basic.mChannelsPerFrame) : nil
            }
            return MovieFacts(codec: codec, width: Int(abs(size.width)), height: Int(abs(size.height)), fps: fps,
                              frames: frames, durationS: seconds, audioRate: audioRate, audioChannels: audioChannels,
                              rotation: [0, 90, 180, 270].contains(rotation) ? rotation : 0)
        }
        if let f = try? DirectLog.probe(url: url) {
            return MovieFacts(codec: f.codec, width: f.width, height: f.height, fps: f.fps, frames: f.frames,
                              durationS: f.durationS, audioRate: f.audioRate, audioChannels: f.audioChannels,
                              rotation: f.rotation)
        }
        return nil
    }

    static func codecName(_ fourCC: FourCharCode) -> String {
        let chars = [24, 16, 8, 0].map { Character(UnicodeScalar(UInt8((fourCC >> $0) & 0xff))) }
        let code = String(chars).trimmingCharacters(in: .whitespaces)
        switch code {
        case "avc1", "avc3": return "h264"
        case "hvc1", "hev1": return "hevc"
        case "av01": return "av1"
        case "vp09": return "vp9"
        case "mp4v": return "mpeg4"
        default: return code
        }
    }

    /// What ImageIO says about a still: stored pixel size and the capture time EXIF records (local time).
    public struct StillFacts: Sendable, Equatable {
        public var width: Int
        public var height: Int
        public var captured: Date?
    }

    public static func stillFacts(url: URL) -> StillFacts? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { return nil }
        let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard w > 0, h > 0 else { return nil }
        var captured: Date?
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
           let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy:MM:dd HH:mm:ss"
            captured = f.date(from: text)
        }
        return StillFacts(width: w, height: h, captured: captured)
    }

    /// "JPEG", "HEIC", "PNG", "DNG": the picture's file type, for the inspector's Type row.
    static func stillType(mime: String?, ext: String) -> String {
        if let mime, let sub = mime.split(separator: "/").last, !sub.isEmpty {
            let s = sub.lowercased()
            if s == "x-adobe-dng" { return "DNG" }
            if s == "heif" { return "HEIF" }
            return s.uppercased()
        }
        switch ext.lowercased() {
        case "jpg", "jpeg": return "JPEG"
        case "heic": return "HEIC"
        case "heif": return "HEIF"
        default: return ext.uppercased()
        }
    }

    /// The catalogue row for one stock file at `url`.
    ///
    /// `item` is what MediaStore said when it was copied — capture time, owner, size, dimensions — and wins
    /// over anything read from the file. Without it, the folder's stock marker supplies the same facts; for a
    /// legacy `Stock/<day>/` file with neither, the file itself, its name and its date are all there is.
    /// A still is one picture: one frame, no duration, no frame rate. A movie gets its real duration, rate
    /// and frame count when AVFoundation or ffprobe can read them, and otherwise MediaStore's duration with no
    /// invented rate. Neither ever carries DirectLog colour.
    ///
    /// Refused unless the file is the copy's own — vouched for by its folder's marker (`isStockPath`), which
    /// `copy` writes before anything is indexed — even when the caller hands over MediaStore facts for it.
    /// An arbitrary photo is never a stock row, whoever asks.
    public static func indexResult(url: URL, item: StockItem?, device: String?) throws -> Catalog.IndexResult {
        let path = url.path
        guard isStockPath(path) else { throw IndexError.notStockPath(path) }
        return try makeResult(url: url, item: item ?? Marker.item(forFile: path), device: device)
    }

    /// The row a phone-page preview plays: the same facts, for a temporary copy in the preview cache, which
    /// no marker lists and which is never written to the catalogue.
    public static func previewResult(url: URL, item: StockItem) throws -> Catalog.IndexResult {
        try makeResult(url: url, item: item, device: nil)
    }

    static func makeResult(url: URL, item: StockItem?, device: String?) throws -> Catalog.IndexResult {
        let path = url.path
        let ext = url.pathExtension
        let kind: MediaKind
        if let item {
            kind = item.kind == .still ? .still : .movie
        } else if let k = mediaKind(forExtension: ext) {
            kind = k
        } else {
            throw IndexError.unsupported(path)
        }
        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        let named = FilenameTimestamp.parse(url.lastPathComponent)?.timeIntervalSince1970

        var clip = Clip(path: path, fingerprint: "", volume: Scanner.volumeName(for: path), fileSize: size,
                        mtime: mtime, shotAt: nil, containerVersion: 0, numFrames: 1, durationS: nil, fps: nil,
                        width: 0, height: 0, deviceModel: device, hasAudio: false, hasGyro: false, hasAccel: false,
                        present: true, indexedAt: Date().timeIntervalSince1970)
        clip.kind = kind
        clip.origin = .stockCamera
        clip.sourceApp = item?.ownerPackage
        var rotation = 0

        switch kind {
        case .still:
            let facts = stillFacts(url: url)
            guard item != nil || facts != nil else { throw IndexError.unreadable(path) }
            clip.width = item.flatMap { $0.width > 0 ? $0.width : nil } ?? facts?.width ?? 0
            clip.height = item.flatMap { $0.height > 0 ? $0.height : nil } ?? facts?.height ?? 0
            clip.numFrames = 1
            clip.codec = stillType(mime: item?.mime, ext: ext)
            clip.shotAt = item?.captureDate?.timeIntervalSince1970 ?? facts?.captured?.timeIntervalSince1970
                ?? named ?? (mtime > 0 ? mtime : nil)
            // The poster is drawn with the EXIF orientation applied, so it is already upright.
            rotation = 0
        case .movie:
            let facts = movieFacts(url: url)
            guard item != nil || facts != nil else { throw IndexError.unreadable(path) }
            clip.width = facts?.width ?? item?.width ?? 0
            clip.height = facts?.height ?? item?.height ?? 0
            clip.durationS = facts?.durationS ?? item?.duration
            clip.fps = facts?.fps
            clip.numFrames = facts?.frames ?? 0
            clip.codec = facts?.codec
            clip.audioRate = facts?.audioRate
            clip.audioChannels = facts?.audioChannels
            clip.hasAudio = (facts?.audioChannels ?? 0) > 0
            clip.shotAt = item?.captureDate?.timeIntervalSince1970 ?? named ?? (mtime > 0 ? mtime : nil)
            rotation = facts?.rotation ?? item.flatMap { $0.orientation }.map { (($0 % 360) + 360) % 360 } ?? 0
        case .mcraw, .mlv:
            throw IndexError.unsupported(path)
        }
        return Catalog.IndexResult(clip: clip, frames: [], rotation: rotation)
    }

    /// The row for a copy of an existing stock row (Copy to… in the library). The copy may land anywhere, so
    /// the marker cannot say what it is: the source row does. Owner, device and capture time come across;
    /// path, volume, size and mtime are the copy's own.
    public static func indexCopy(of source: Clip, at url: URL) throws -> Catalog.IndexResult {
        guard source.isStock else { throw IndexError.notStockPath(url.path) }
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        var clip = source
        clip.id = 0
        clip.path = url.path
        clip.volume = Scanner.volumeName(for: url.path)
        clip.fileSize = (attrs[.size] as? NSNumber)?.int64Value ?? source.fileSize
        clip.mtime = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? source.mtime
        clip.present = true
        clip.indexedAt = Date().timeIntervalSince1970
        // Annotations travel through `copyAnnotations`, as for every other copy.
        clip.rating = 0; clip.flag = 0; clip.label = nil; clip.tags = nil; clip.notes = nil
        let rotation = clip.kind == .movie ? (movieFacts(url: url)?.rotation ?? 0) : 0
        return Catalog.IndexResult(clip: clip, frames: [], rotation: rotation)
    }

    /// One file to catalogue: where it is, and what MediaStore said about it when it was copied (nil when only
    /// the folder's stock marker, or the legacy `Stock/<day>/` folder, can say).
    public struct IndexEntry: Sendable {
        public let url: URL
        public let item: StockItem?
        public init(url: URL, item: StockItem?) { self.url = url; self.item = item }
    }

    public struct IndexReport: Sendable {
        public struct Row: Sendable, Equatable {
            public let path: String
            public let id: Int64
            /// False when the path already had a row (re-indexed in place; annotations kept).
            public let isNew: Bool
        }
        public var indexed: [Row] = []
        public var failed: [(path: String, reason: String)] = []
        public var posters = 0
        public init() {}
        public var ids: [Int64] { indexed.map(\.id) }
    }

    /// The entries that `copy` landed, or found already there: copied and skipped results with a local path,
    /// paired with the items they came from.
    public static func indexEntries(for report: CopyReport, items: [StockItem]) -> [IndexEntry] {
        let byRemote = Dictionary(items.map { ($0.remotePath, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        return report.results.compactMap { r in
            guard r.outcome != .failed, let local = r.localPath, seen.insert(local).inserted else { return nil }
            return IndexEntry(url: URL(fileURLWithPath: local), item: byRemote[r.remotePath])
        }
    }

    /// Catalogue stock files as stock rows and give each a poster.
    ///
    /// Upserts by path, so indexing the same file twice updates its row rather than adding one, and the
    /// rating, flag, label, tags and notes stay as they were. An entry without MediaStore facts keeps the
    /// owner, device and capture time an earlier index recorded. A poster is rendered only when the row has
    /// none, so a rotated poster is not replaced. Files the stock source did not copy — no item, no marker
    /// entry, not under the legacy `Stock/<day>/` — are refused. `owner` names the camera app for entries
    /// MediaStore said nothing about (the CLI's `--owner`); an entry's own item, or its marker, wins.
    public static func index(_ entries: [IndexEntry], into catalog: Catalog, device: String?,
                             owner: String? = nil, renderPosters: Bool = true,
                             posterURL: (Int64) -> URL = { VaultPaths.posterURL($0) }) -> IndexReport {
        var report = IndexReport()
        for entry in entries {
            let path = entry.url.path
            do {
                guard FileManager.default.fileExists(atPath: path) else {
                    report.failed.append((path, "file missing")); continue
                }
                var result = try indexResult(url: entry.url, item: entry.item, device: device)
                if result.clip.sourceApp == nil, let owner, !owner.isEmpty, !isMotionCam(owner) { result.clip.sourceApp = owner }
                let existingId = try catalog.rowId(atPath: path)
                if entry.item == nil, let id = existingId, let old = try catalog.clip(id: id), old.isStock {
                    result.clip.sourceApp = result.clip.sourceApp ?? old.sourceApp
                    result.clip.deviceModel = result.clip.deviceModel ?? old.deviceModel
                    if let shot = old.shotAt { result.clip.shotAt = shot }
                }
                let id = try catalog.upsert(result)
                report.indexed.append(.init(path: path, id: id, isNew: existingId == nil))
                if renderPosters {
                    let poster = posterURL(id)
                    if !FileManager.default.fileExists(atPath: poster.path) {
                        let c = result.clip
                        let request = PosterGenerator.Request(clipId: id, path: path, width: c.width, height: c.height,
                                                              fps: c.fps ?? 0, rotation: result.rotation,
                                                              frameCount: c.numFrames, kind: c.kind)
                        if case .written = PosterGenerator.render(request, to: poster) { report.posters += 1 }
                    }
                }
            } catch {
                report.failed.append((path, "\(error)"))
            }
        }
        return report
    }
}
