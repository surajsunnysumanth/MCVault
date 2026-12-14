import CoreGraphics
import Foundation
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import XCTest
@testable import MCRAWCore

/// Cataloguing what the phone page's stock source copied: stock rows with their own origin, a still kind that
/// is one picture, a movie kind that is never DirectLog, and a scan that never picks any of it up on its own —
/// even though stock copies now share the destination's ordinary day folders with MotionCam's clips. Every
/// file here is synthetic — a few-pixel JPEG drawn in the test and a one-second test pattern from ffmpeg.
final class StockIndexTests: XCTestCase {
    private var dir: URL!
    /// The destination's ordinary day folder, where `StockCamera.copy` now files stock media.
    private var stockDay: URL!
    private var thumbs: URL!
    private let samsung = "com.sec.android.app.camera"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("stock-index-\(UUID().uuidString)")
        stockDay = dir.appendingPathComponent("Footage/20260314", isDirectory: true)
        thumbs = dir.appendingPathComponent("thumbs", isDirectory: true)
        try FileManager.default.createDirectory(at: stockDay, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
    }

    /// What `StockCamera.copy` leaves behind for a file it landed: the file, and its line in the day folder's
    /// stock marker.
    @discardableResult
    private func marked(_ file: URL, _ item: StockCamera.StockItem) throws -> StockCamera.StockItem {
        try StockCamera.Marker.record(item, at: file)
        return item
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    // MARK: fixtures

    /// A `w`×`h` JPEG, left half red and right half blue, with an EXIF orientation tag.
    @discardableResult
    private func jpeg(_ url: URL, w: Int = 40, h: Int = 30, orientation: Int = 1) throws -> URL {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: w / 2, y: 0, width: w - w / 2, height: h))
        let image = try XCTUnwrap(ctx.makeImage())
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return url
    }

    /// One second of ffmpeg's test pattern at 30 fps, 64×48, H.264 (MPEG-4 Part 2 if libx264 is missing).
    private func movie(_ url: URL) throws -> URL {
        let ffmpeg = Tool.locate("ffmpeg")
        guard FileManager.default.isExecutableFile(atPath: ffmpeg) else { throw XCTSkip("no ffmpeg") }
        for codec in [["-c:v", "libx264", "-pix_fmt", "yuv420p"], ["-c:v", "mpeg4"]] {
            try? FileManager.default.removeItem(at: url)
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=64x48:rate=30", "-t", "1"]
                + codec + ["-f", "mp4", url.path]
            try p.run(); p.waitUntilExit()
            if p.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) { return url }
        }
        throw XCTSkip("ffmpeg could not write a test movie")
    }

    private func item(_ url: URL, kind: StockCamera.Kind, w: Int, h: Int, duration: Double? = nil,
                      owner: String? = "com.sec.android.app.camera") -> StockCamera.StockItem {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        return StockCamera.StockItem(remotePath: "/storage/emulated/0/DCIM/Camera/\(url.lastPathComponent)",
                                     displayName: url.lastPathComponent, size: size,
                                     captureDate: Date(timeIntervalSince1970: 1_773_480_000), duration: duration,
                                     width: w, height: h, orientation: 0,
                                     mime: kind == .still ? "image/jpeg" : "video/mp4",
                                     ownerPackage: owner, kind: kind, ownerConfident: owner != nil)
    }

    private func catalog() throws -> Catalog { try Catalog(url: dir.appendingPathComponent("t.db")) }

    private func posterURL(_ id: Int64) -> URL { thumbs.appendingPathComponent("\(id).jpg") }

    // MARK: schema

    /// A catalogue from before origins existed opens with every row as MotionCam's, kind and all untouched.
    func testOldCatalogueMigratesEveryRowToMotionCam() throws {
        let url = dir.appendingPathComponent("old.db")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        let old = """
        CREATE TABLE clips (id INTEGER PRIMARY KEY, path TEXT NOT NULL UNIQUE, fingerprint TEXT NOT NULL DEFAULT '',
            volume TEXT NOT NULL DEFAULT '', file_size INTEGER NOT NULL, mtime REAL NOT NULL, shot_at REAL,
            container_version INTEGER NOT NULL, num_frames INTEGER NOT NULL, duration_s REAL, fps REAL,
            width INTEGER NOT NULL DEFAULT 0, height INTEGER NOT NULL DEFAULT 0, iso INTEGER, lens_mm REAL,
            aperture REAL, exposure_ns REAL, focus_distance REAL, is_binned INTEGER, cfa TEXT, orientation INTEGER,
            device_model TEXT, camera_id TEXT, app_version TEXT, capture_mode TEXT,
            has_audio INTEGER NOT NULL DEFAULT 0, audio_rate INTEGER, audio_channels INTEGER,
            has_gyro INTEGER NOT NULL DEFAULT 0, has_accel INTEGER NOT NULL DEFAULT 0,
            gps_lat REAL, gps_lon REAL, gps_alt REAL, num_segments INTEGER,
            present INTEGER NOT NULL DEFAULT 1, indexed_at REAL NOT NULL,
            kind TEXT NOT NULL DEFAULT 'mcraw', rating INTEGER NOT NULL DEFAULT 0);
        INSERT INTO clips (path, file_size, mtime, container_version, num_frames, indexed_at, kind, rating)
            VALUES ('/v/a.mcraw', 1, 0, 1, 10, 0, 'mcraw', 4), ('/v/b.mov', 1, 0, 0, 10, 0, 'movie', 0);
        """
        XCTAssertEqual(sqlite3_exec(db, old, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)

        let cat = try Catalog(url: url)
        let rows = try cat.find(order: "id", limit: 10)
        XCTAssertEqual(rows.map(\.origin), [.motionCam, .motionCam])
        XCTAssertEqual(rows.map(\.kind), [.mcraw, .movie])
        XCTAssertEqual(rows.map(\.format), [.mcraw, .directLog], "an old movie row is still DirectLog")
        XCTAssertEqual(rows[0].rating, 4, "annotations survive the migration")
        XCTAssertNil(rows[0].sourceApp)
    }

    // MARK: stills

    func testStockStillIsOnePictureWithAnUprightPoster() throws {
        let file = try jpeg(stockDay.appendingPathComponent("20260314_091502.jpg"), w: 40, h: 30, orientation: 6)
        let cat = try catalog()
        let still = try marked(file, item(file, kind: .still, w: 40, h: 30))
        let report = StockCamera.index([.init(url: file, item: still)],
                                       into: cat, device: "sm-s938b", posterURL: posterURL)
        XCTAssertEqual(report.failed.count, 0, "\(report.failed)")
        XCTAssertEqual(report.indexed.count, 1)
        XCTAssertEqual(report.posters, 1)
        let c = try XCTUnwrap(cat.clip(id: report.ids[0]))
        XCTAssertEqual(c.kind, .still)
        XCTAssertEqual(c.origin, .stockCamera)
        XCTAssertEqual(c.format, .still)
        XCTAssertEqual(c.numFrames, 1)
        XCTAssertEqual(c.videoFrames, 0, "a still adds no frames to a sum")
        XCTAssertNil(c.durationS)
        XCTAssertNil(c.fps)
        XCTAssertEqual(c.width, 40)
        XCTAssertEqual(c.height, 30)
        XCTAssertEqual(c.codec, "JPEG")
        XCTAssertEqual(c.sourceApp, samsung)
        XCTAssertEqual(c.stockOwnerLabel, "Samsung Camera")
        XCTAssertEqual(c.deviceModel, "sm-s938b")
        XCTAssertEqual(c.shotAt, 1_773_480_000, "MediaStore's capture time wins")
        XCTAssertNil(c.colourBadge)
        XCTAssertFalse(c.hasRawFrames)
        XCTAssertEqual(try cat.appliedRotation(for: c.id), 0, "the poster carries the EXIF turn itself")

        // EXIF orientation 6 is a quarter turn: the 40×30 stored picture is a 30×40 portrait poster.
        let poster = try XCTUnwrap(CGImageSourceCreateWithURL(posterURL(c.id) as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(poster, 0, nil) as? [CFString: Any])
        XCTAssertEqual((props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, 30)
        XCTAssertEqual((props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, 40)
    }

    /// A file in the legacy `Stock/<day>/` folder (where Phase A/B copied) has no marker and no MediaStore
    /// facts: it is still a stock row, read from the file itself.
    func testLegacyStockFolderStillIsReadFromTheFile() throws {
        let legacy = dir.appendingPathComponent("Footage/Stock/20260314", isDirectory: true)
        try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
        let file = try jpeg(legacy.appendingPathComponent("20260314_093318.jpg"), w: 24, h: 16)
        let cat = try catalog()
        let report = StockCamera.index([.init(url: file, item: nil)], into: cat, device: nil, renderPosters: false)
        let c = try XCTUnwrap(cat.clip(id: try XCTUnwrap(report.ids.first)))
        XCTAssertEqual(c.kind, .still)
        XCTAssertEqual(c.origin, .stockCamera)
        XCTAssertEqual(c.width, 24)
        XCTAssertEqual(c.height, 16)
        XCTAssertNil(c.sourceApp, "the owner is not guessed")
        XCTAssertNotNil(c.shotAt, "the name's date stands in for MediaStore's")
    }

    // MARK: movies

    func testStockMovieHasRealMetadataAndIsNeverDirectLog() throws {
        // A DirectLog-shaped name on purpose: the marker says it is the phone camera's movie.
        let file = try movie(stockDay.appendingPathComponent("20260314_092611_awg3_logC3.mov"))
        let cat = try catalog()
        let video = try marked(file, item(file, kind: .video, w: 64, h: 48, duration: 1))
        let report = StockCamera.index([.init(url: file, item: video)],
                                       into: cat, device: nil, posterURL: posterURL)
        XCTAssertEqual(report.failed.count, 0, "\(report.failed)")
        let c = try XCTUnwrap(cat.clip(id: report.ids[0]))
        XCTAssertEqual(c.kind, .movie)
        XCTAssertEqual(c.origin, .stockCamera)
        XCTAssertEqual(c.format, .stockMovie)
        XCTAssertEqual(c.width, 64)
        XCTAssertEqual(c.height, 48)
        XCTAssertEqual(try XCTUnwrap(c.fps), 30, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(c.durationS), 1, accuracy: 0.05)
        XCTAssertEqual(c.numFrames, 30)
        XCTAssertNotNil(c.codec)
        XCTAssertNil(c.colorSpace, "no DirectLog colour is read from the name")
        XCTAssertNil(c.transfer)
        XCTAssertNil(c.colourBadge)
        XCTAssertTrue(FileManager.default.fileExists(atPath: posterURL(c.id).path), "the poster comes with the row")

        // Even with colour fields set, a stock movie never draws a DirectLog chip.
        var tagged = c
        tagged.colorSpace = "ARRI Wide Gamut 3"; tagged.transfer = "ARRI Log C3"
        XCTAssertNil(tagged.colourBadge)
        tagged.origin = .motionCam
        XCTAssertEqual(tagged.colourBadge, "AWG3 · Log C3", "the same fields on a MotionCam row are DirectLog")
    }

    // MARK: re-indexing

    func testReindexingTheSamePathKeepsOneRowAndItsAnnotations() throws {
        let file = try jpeg(stockDay.appendingPathComponent("20260314_094640.jpg"))
        let cat = try catalog()
        try marked(file, item(file, kind: .still, w: 40, h: 30))
        let first = StockCamera.index([.init(url: file, item: item(file, kind: .still, w: 40, h: 30))],
                                      into: cat, device: "sm-s938b", posterURL: posterURL)
        let id = try XCTUnwrap(first.ids.first)
        XCTAssertTrue(first.indexed[0].isNew)
        try cat.updateMeta(clipId: id, rating: 4, label: .some("green"), tags: .some("beach"), notes: .some("keeper"),
                           flag: 1)
        try cat.setRotationOverride(clipId: id, degrees: 90)

        // Again after another copy, then again from the marker alone (no MediaStore facts handed over).
        let second = StockCamera.index([.init(url: file, item: item(file, kind: .still, w: 40, h: 30))],
                                       into: cat, device: "sm-s938b", posterURL: posterURL)
        let third = StockCamera.index([.init(url: file, item: nil)], into: cat, device: nil, posterURL: posterURL)
        XCTAssertEqual(second.ids, [id])
        XCTAssertEqual(third.ids, [id])
        XCTAssertFalse(second.indexed[0].isNew)
        XCTAssertEqual(second.posters + third.posters, 0, "an existing poster (perhaps rotated) is kept")

        let rows = try cat.find(order: "id", limit: 10)
        XCTAssertEqual(rows.count, 1, "no duplicate row")
        let c = rows[0]
        XCTAssertEqual(c.rating, 4); XCTAssertEqual(c.flag, 1); XCTAssertEqual(c.label, "green")
        XCTAssertEqual(c.tags, "beach"); XCTAssertEqual(c.notes, "keeper")
        XCTAssertEqual(try cat.appliedRotation(for: id), 90, "a corrected rotation survives")
        XCTAssertEqual(c.sourceApp, samsung, "a marker-only re-index keeps the owner the marker recorded")
        XCTAssertEqual(c.deviceModel, "sm-s938b")
        XCTAssertEqual(c.origin, .stockCamera)
    }

    // MARK: what a scan does not do

    /// A day folder holds MotionCam's clips and stock copies side by side. A scan finds MotionCam's — a
    /// DirectLog movie in the same folder included — and none of the stock files, not even the marked movie
    /// with a DirectLog-shaped name; photos and phone movies are never discovered at all.
    func testOrdinaryScanNeverIngestsStockFilesFromTheSharedDayFolder() throws {
        let still = try jpeg(stockDay.appendingPathComponent("20260314_091502.jpg"))
        let mp4 = stockDay.appendingPathComponent("20260314_092611.mp4")
        try Data(repeating: 0, count: 64).write(to: mp4)
        // A DirectLog-shaped .mov the marker lists is the stock camera's, not MotionCam's.
        let stockMov = stockDay.appendingPathComponent("20260314_092700_awg3_logC3.mov")
        try Data(repeating: 0, count: 64).write(to: stockMov)
        try marked(still, item(still, kind: .still, w: 40, h: 30))
        try marked(mp4, item(mp4, kind: .video, w: 64, h: 48, duration: 1))
        try marked(stockMov, item(stockMov, kind: .video, w: 64, h: 48, duration: 1))
        // MotionCam's own DirectLog movie in the same day folder, not in the marker: a scan's to find.
        let motionCam = stockDay.appendingPathComponent("20260314_093000_awg3_logC3.mov")
        try Data(repeating: 1, count: 64).write(to: motionCam)
        // A photo dropped into the day folder by hand: no marker line, so neither a scan's nor stock.
        let dropped = try jpeg(stockDay.appendingPathComponent("20260314_095959.jpg"))
        // Loose camera files elsewhere are not catalogued either: only MotionCam's own formats are.
        let loose = dir.appendingPathComponent("Footage/Loose", isDirectory: true)
        try FileManager.default.createDirectory(at: loose, withIntermediateDirectories: true)
        try jpeg(loose.appendingPathComponent("20260314_100745.jpg"))
        try Data(repeating: 0, count: 64).write(to: loose.appendingPathComponent("20260314_102120.mp4"))
        let directLog = loose.appendingPathComponent("20260314_092700_awg3_logC3.mov")
        try Data(repeating: 0, count: 64).write(to: directLog)

        // Folder + name: the enumerator may report the temporary folder through /private.
        func key(_ u: URL) -> String { u.deletingLastPathComponent().lastPathComponent + "/" + u.lastPathComponent }
        let found = Scanner.discover(roots: [dir.appendingPathComponent("Footage")]).map(key).sorted()
        XCTAssertEqual(found, [key(motionCam), key(directLog)].sorted(),
                       "the MotionCam movies are discovered; no stock file and no photo is")

        let cat = try catalog()
        _ = Scanner.scan(roots: [stockDay], catalog: cat)
        XCTAssertEqual(try cat.find(limit: 10).filter(\.isStock).count, 0, "a scan of the day folder makes no stock rows")
        XCTAssertFalse(StockCamera.isStockPath(dropped.path), "a file the marker does not list is not stock")
        XCTAssertFalse(StockCamera.isStockPath(motionCam.path))
    }

    /// Handing over MediaStore facts is not enough: a file no marker lists is refused, so an arbitrary photo
    /// can never be made a stock row.
    func testIndexRefusesFilesTheMarkerDoesNotList() throws {
        let elsewhere = dir.appendingPathComponent("Footage/Elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        let file = try jpeg(elsewhere.appendingPathComponent("20260314_091502.jpg"))
        let inDay = try jpeg(stockDay.appendingPathComponent("20260314_091503.jpg"))
        let cat = try catalog()
        let report = StockCamera.index([.init(url: file, item: item(file, kind: .still, w: 40, h: 30)),
                                        .init(url: inDay, item: item(inDay, kind: .still, w: 40, h: 30))],
                                       into: cat, device: nil, renderPosters: false)
        XCTAssertEqual(report.indexed.count, 0)
        XCTAssertEqual(report.failed.count, 2)
        XCTAssertEqual(try cat.find(limit: 10).count, 0)
    }

    /// A marker vouches for a name at the size it recorded: a different file put in its place later is not stock.
    func testMarkerVouchesForTheFileItRecordedOnly() throws {
        let file = try jpeg(stockDay.appendingPathComponent("20260314_091502.jpg"))
        try marked(file, item(file, kind: .still, w: 40, h: 30))
        XCTAssertTrue(StockCamera.isStockPath(file.path))
        XCTAssertEqual(StockCamera.Marker.listed(in: stockDay), ["20260314_091502.jpg"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: stockDay.appendingPathComponent(".mcvault-stock.json").path))
        try Data(repeating: 9, count: 7).write(to: file)
        XCTAssertFalse(StockCamera.isStockPath(file.path), "replaced by a different file")
        XCTAssertEqual(StockCamera.Marker.listed(in: stockDay), [])
    }

    func testLegacyStockFolderIsStillRecognised() {
        XCTAssertTrue(StockCamera.isStockPath("/Volumes/V/Footage/Stock/20260314/20260314_091502.jpg"))
        XCTAssertTrue(StockCamera.isStockPath("/Volumes/V/Footage/Stock/Undated/IMG_0001.jpg"))
        XCTAssertFalse(StockCamera.isStockPath("/Volumes/V/Footage/Stock/20260314.jpg"))
        XCTAssertFalse(StockCamera.isStockPath("/Volumes/V/Footage/Stock/2026031/a.jpg"))
        XCTAssertFalse(StockCamera.isStockPath("/Volumes/V/Footage/stock/20260314/a.jpg"))
        XCTAssertFalse(StockCamera.isStockPath("/Volumes/V/Footage/Stock/20260314/sub/a.jpg"))
        // The ordinary day folder is not stock by its name alone.
        XCTAssertFalse(StockCamera.isStockPath("/Volumes/V/Footage/20260314/a.jpg"))
    }

    /// Only what landed — copied, or already there — is catalogued; a failure adds nothing.
    func testIndexEntriesComeFromWhatTheCopyLanded() {
        func it(_ n: String) -> StockCamera.StockItem {
            StockCamera.StockItem(remotePath: "/sdcard/DCIM/Camera/\(n)", displayName: n, size: 1, captureDate: nil,
                                  duration: nil, width: 1, height: 1, orientation: nil, mime: "image/jpeg",
                                  ownerPackage: samsung, kind: .still, ownerConfident: true)
        }
        let items = [it("a.jpg"), it("b.jpg"), it("c.jpg")]
        var report = StockCamera.CopyReport()
        report.results = [
            .init(remotePath: items[0].remotePath, localPath: "/D/Undated/a.jpg", bytes: 1, outcome: .copied),
            .init(remotePath: items[1].remotePath, localPath: "/D/20260314/b.jpg", bytes: 0, outcome: .skipped),
            .init(remotePath: items[2].remotePath, localPath: nil, bytes: 0, outcome: .failed, note: "short pull"),
        ]
        let entries = StockCamera.indexEntries(for: report, items: items)
        XCTAssertEqual(entries.map(\.url.lastPathComponent), ["a.jpg", "b.jpg"])
        XCTAssertEqual(entries.map { $0.item?.displayName }, ["a.jpg", "b.jpg"])
    }

    // MARK: copies and hand-offs

    /// Copy to… on a stock row lands where no marker lists it and is still a stock row, owner and all.
    func testLibraryCopyOfAStockRowStaysStock() throws {
        let file = try jpeg(stockDay.appendingPathComponent("20260314_102533.jpg"))
        try marked(file, item(file, kind: .still, w: 40, h: 30))
        let cat = try catalog()
        let id = try XCTUnwrap(StockCamera.index([.init(url: file, item: item(file, kind: .still, w: 40, h: 30))],
                                                 into: cat, device: "sm-s938b", renderPosters: false).ids.first)
        try cat.updateMeta(clipId: id, rating: 5)
        let dest = dir.appendingPathComponent("Selects", isDirectory: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        var env = ClipMover.Environment()
        env.journalURL = dir.appendingPathComponent("moves.json")
        env.index = { _ in throw StockCamera.IndexError.unsupported("the scanner must not be asked") }
        let report = ClipMover.copy(clipIds: [id], to: dest, catalog: cat, organiseByDate: false, env: env)
        XCTAssertFalse(report.refused)
        let rows = try cat.find(order: "id", limit: 10)
        XCTAssertEqual(rows.count, 2, "\(report.lines)")
        let copy = try XCTUnwrap(rows.first { $0.id != id })
        XCTAssertEqual(copy.origin, .stockCamera)
        XCTAssertEqual(copy.kind, .still)
        XCTAssertEqual(copy.sourceApp, samsung)
        XCTAssertEqual(copy.deviceModel, "sm-s938b")
        XCTAssertTrue(copy.path.hasPrefix(dest.path))
        XCTAssertEqual(copy.rating, 5, "annotations follow a copy as for any clip")
    }

    func testResolveSendRoutesStockMedia() throws {
        let file = try jpeg(stockDay.appendingPathComponent("20260314_091502.jpg"))
        var still = Clip(path: file.path, volume: "V", fileSize: 1, mtime: 0, shotAt: nil,
                         containerVersion: 0, numFrames: 1, durationS: nil, fps: nil, width: 40, height: 30,
                         hasAudio: false, hasGyro: false, hasAccel: false, present: true, indexedAt: 0)
        still.kind = .still; still.origin = .stockCamera; still.id = 1
        var movie = still
        movie.kind = .movie; movie.path = "/D/Stock/20260314/b.mp4"; movie.numFrames = 30; movie.fps = 30; movie.id = 2
        movie.shotAt = 100; still.shotAt = 200   // the timeline runs in shooting order
        let m = try ResolveSend.manifest(for: [movie, still], project: "P", timeline: "T", bin: nil,
                                         useCurrentProject: false, rotations: [:])
        XCTAssertEqual(m.items.map(\.route), [.movie, .still])
        XCTAssertEqual(m.items[1].end, 29, "a still holds one second at the movie's 30 fps")
        XCTAssertEqual(movie.format, .stockMovie)
        XCTAssertFalse(movie.hasRawFrames)
    }
}
