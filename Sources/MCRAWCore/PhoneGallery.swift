import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The phone page's gallery as data: which rows it shows, what it counts, and what a batch may do with them.
///
/// Two sources share one gallery. MotionCam's folders are listed over adb and their recordings are clips in
/// the old sense — counted, "new since", offloadable. The phone's own camera roll (the stock source, opt-in
/// per phone) arrives from MediaStore as `StockItem`s and travels as `RemoteEntry(stock:)`: the same list and
/// grid, the same selection and sorting, but never in a MotionCam total.
public enum PhoneGallery {

    /// The stock source's id where the page needs one beside its MotionCam folders (the source chips, a
    /// row's source tag). Like `mcvault:motioncam`, no phone path can be called this.
    public static let stockSource = "mcvault:stock"

    public enum Sort: Sendable { case name, shot, size }

    /// The phone page's Type filter: moving pictures (every recording, and the camera roll's videos), or the
    /// camera roll's photographs.
    public enum Media: String, Sendable, CaseIterable {
        case all, videos, photos

        public func includes(_ e: AndroidOffload.RemoteEntry) -> Bool {
            switch self {
            case .all: return true
            case .videos: return !e.isStill
            // A folder only ever lists recordings, so it has no photo to lead to.
            case .photos: return e.isStill
            }
        }
    }

    /// Folders first (by name), then the clips — MotionCam recordings from `listed`, and the stock items too
    /// when `includeStock` — sorted together, filtered by `query` on the name. Anything else a MotionCam
    /// folder holds (a stray `.jpg`, another app's `.mov`) is not a row. Nothing under a folder in `hidden`
    /// is a row either: the source bar has it switched off. `media` narrows what is left to videos or photos.
    public static func arrange(_ listed: [AndroidOffload.RemoteEntry], stock: [StockCamera.StockItem],
                               includeStock: Bool, hidden: Set<String> = [], media: Media = .all, query: String = "",
                               sort: Sort = .name, ascending: Bool = true) -> [AndroidOffload.RemoteEntry] {
        let q = query.lowercased()
        let listed = hidden.isEmpty ? listed
            : listed.filter { e in !hidden.contains { AndroidOffload.isUnder(e.path, root: $0) } }
        func matches(_ e: AndroidOffload.RemoteEntry) -> Bool { q.isEmpty || e.name.lowercased().contains(q) }
        let dirs = listed.filter { $0.isDirectory && matches($0) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var clips = listed.filter { $0.isRecording && matches($0) }
        if includeStock {
            let known = Set(clips.map(\.path))
            clips += stock.map(AndroidOffload.RemoteEntry.init(stock:)).filter { matches($0) && !known.contains($0.path) }
        }
        switch sort {
        case .shot: clips.sort { (shotTime($0), $0.name) < (shotTime($1), $1.name) }
        case .size: clips.sort { ($0.size, $0.name) < ($1.size, $1.name) }
        case .name: clips.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return (dirs + (ascending ? clips : clips.reversed())).filter(media.includes)
    }

    /// When a row was shot, for the Shot sort: a stock item's MediaStore capture time; a MotionCam recording's
    /// time from its name (`261121_151521_…`), which survives a phone-side copy that bumps the file's mtime,
    /// else its mtime. So the two sources interleave by when they were really shot.
    public static func shotTime(_ e: AndroidOffload.RemoteEntry) -> Int64 {
        if e.isStock { return e.mtime }
        if let named = FilenameTimestamp.parse(e.name) { return Int64(named.timeIntervalSince1970) }
        if let named = BlackmagicCamera.date(forFileName: e.name, writtenAt: TimeInterval(e.mtime)) { return Int64(named.timeIntervalSince1970) }
        return e.mtime
    }

    /// What the page's header says about the rows in view, kept apart by source: the MotionCam figures are
    /// exactly what they were before stock existed.
    public struct Tally: Sendable, Equatable {
        public var motionCam = 0
        public var motionCamBytes: Int64 = 0
        public var stockVideos = 0
        public var stockStills = 0
        public var stockBytes: Int64 = 0
        public var stock: Int { stockVideos + stockStills }
        public var videos: Int { motionCam + stockVideos }
        public var photos: Int { stockStills }
    }

    public static func tally(_ entries: [AndroidOffload.RemoteEntry]) -> Tally {
        var t = Tally()
        for e in entries where e.isClip {
            if let item = e.stock {
                if item.kind == .still { t.stockStills += 1 } else { t.stockVideos += 1 }
                t.stockBytes += e.size
            } else {
                t.motionCam += 1
                t.motionCamBytes += e.size
            }
        }
        return t
    }

    /// A selection split for the transfer: MotionCam recordings for `AndroidOffload.transfer`, stock items for
    /// `StockCamera.copy`. Both take either mode.
    public struct Batch: Sendable, Equatable {
        public var motionCam: [AndroidOffload.RemoteFile] = []
        public var stock: [StockCamera.StockItem] = []
        public var isEmpty: Bool { motionCam.isEmpty && stock.isEmpty }
        public init(motionCam: [AndroidOffload.RemoteFile] = [], stock: [StockCamera.StockItem] = []) {
            self.motionCam = motionCam; self.stock = stock
        }
    }

    public static func batch(_ entries: [AndroidOffload.RemoteEntry]) -> Batch {
        var b = Batch()
        for e in entries where e.isClip {
            if let item = e.stock { b.stock.append(item) } else { b.motionCam.append(e.remoteFile) }
        }
        return b
    }

    /// The whole batch against the destination's free space — MotionCam files where `AndroidOffload.transfer`
    /// will put them, stock items where `StockCamera.copy` will — so a mixed batch is refused up front rather
    /// than running out half-way through its second part.
    public static func checkSpace(_ batch: Batch, source: String, sourceRoots: [String], destination: URL,
                                  mode: AndroidOffload.Mode, serial: String? = nil) throws {
        if let name = AndroidOffload.missingDrive(for: destination) { throw AndroidOffload.Failure.driveNotConnected(name) }
        // An iPhone Offload reads each file twice, so the largest is on disk twice for a while.
        let twice = mode == .offload && IPhone.isIPhone(serial)
            ? (batch.motionCam.map(\.size) + batch.stock.map(\.size)).max() ?? 0 : 0
        let needed = AndroidOffload.bytesNeeded(batch.motionCam, source: source, sourceRoots: sourceRoots,
                                                destination: destination, mode: mode)
            + StockCamera.bytesNeeded(batch.stock, destination: destination, mode: mode) + twice
        guard let available = AndroidOffload.availableBytes(at: destination) else { return }
        if AndroidOffload.spaceShortfall(needed: needed, available: available) != nil {
            throw AndroidOffload.Failure.insufficientSpace(needed: needed, available: available,
                                                           volume: AndroidOffload.volumeName(destination))
        }
    }

    /// One stock copy's result as the phone page's batch records a file, filed
    /// under the stock source rather than a MotionCam folder.
    public static func fileResult(_ r: StockCamera.CopyResult, item: StockCamera.StockItem?) -> AndroidOffload.FileResult {
        let outcome: AndroidOffload.FileResult.Outcome = switch r.outcome {
        case .copied: .copied
        case .skipped: .skipped
        case .failed: .failed
        }
        return AndroidOffload.FileResult(remotePath: r.remotePath, localPath: r.localPath, size: item?.size ?? r.bytes,
                                         mtime: item?.captureDate.map { Int64($0.timeIntervalSince1970) },
                                         md5: r.md5, outcome: outcome, phoneDeleted: r.phoneDeleted, note: r.note, sourceRoot: stockSource)
    }

    // MARK: stills

    /// A still, decoded upright (its EXIF orientation applied) and no larger than `maxPixel` on its long side.
    public static func stillImage(at url: URL, maxPixel: Int = 1600) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The phone tile's JPEG for a still: ImageIO rather than ffmpeg, which reads HEIC poorly and ignores
    /// EXIF orientation. Written where `AndroidOffload.thumbURL` looks.
    @discardableResult
    public static func renderStillThumb(from file: URL, remote: String, size: Int64, serial: String?) -> URL? {
        guard let image = stillImage(at: file, maxPixel: 480) else { return nil }
        let out = AndroidOffload.thumbURL(remote: remote, size: size, serial: serial)
        try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out : nil
    }
}
