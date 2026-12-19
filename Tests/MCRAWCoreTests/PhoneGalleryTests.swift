import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import MCRAWCore

/// The phone gallery with the stock source in it: stock stills and videos are rows of the same list and grid
/// as MotionCam's recordings, but only when the source is included, never in MotionCam's counts, never in an
/// Offload — and a Copy files them into the normal day folders and catalogues them as STOCK. Every name, date
/// and file here is synthetic.
final class PhoneGalleryTests: XCTestCase {
    typealias E = AndroidOffload.RemoteEntry
    private let cam = "/storage/emulated/0/DCIM/Camera"
    private let root = "/sdcard/Documents/MotionCam"
    private let samsung = "com.sec.android.app.camera"

    /// 09:00 on 14 March 2026 in this Mac's time zone — the clock MotionCam's names are read in.
    private var nine: Date { FilenameTimestamp.parse("20260314_090000.jpg")! }

    private func stock(_ name: String, _ kind: StockCamera.Kind, minutes: Double, size: Int64 = 100) -> StockCamera.StockItem {
        StockCamera.StockItem(remotePath: "\(cam)/\(name)", displayName: name, size: size,
                              captureDate: nine.addingTimeInterval(minutes * 60),
                              duration: kind == .video ? 12.5 : nil, width: 4000, height: 3000, orientation: 0,
                              mime: kind == .video ? "video/mp4" : "image/jpeg", ownerPackage: samsung, kind: kind,
                              ownerConfident: true)
    }

    private var listing: [E] {
        [
            E(name: "Trip", path: "\(root)/Trip", isDirectory: true, size: 0, mtime: 1_773_480_000),
            E(name: "260314_091000_VIDEO_23mm.mcraw", path: "\(root)/260314_091000_VIDEO_23mm.mcraw",
              isDirectory: false, size: 1_000, mtime: 1_900_000_000),
            E(name: "260314_093000_VIDEO_23mm.mcraw", path: "\(root)/260314_093000_VIDEO_23mm.mcraw",
              isDirectory: false, size: 3_000, mtime: 1_800_000_000),
            // Not a recording: another app's photo in MotionCam's folder is not a row.
            E(name: "IMG_0001.jpg", path: "\(root)/IMG_0001.jpg", isDirectory: false, size: 5, mtime: 0),
        ]
    }

    private var roll: [StockCamera.StockItem] {
        [stock("20260314_090500.jpg", .still, minutes: 5),
         // A DirectLog-shaped name on purpose: a stock item is never a MotionCam recording, whatever it is called.
         stock("20260314_092000_awg3_logC3.mov", .video, minutes: 20, size: 2_000)]
    }

    // MARK: rows

    func testGalleryListsStockVideoAndStillBesideMotionCam() {
        let rows = PhoneGallery.arrange(listing, stock: roll, includeStock: true)
        XCTAssertEqual(rows.first?.name, "Trip", "folders first")
        let clips = rows.filter(\.isClip)
        XCTAssertEqual(clips.count, 4)
        let still = try? XCTUnwrap(clips.first { $0.name == "20260314_090500.jpg" })
        let video = try? XCTUnwrap(clips.first { $0.name.hasSuffix(".mov") && $0.isStock })
        XCTAssertEqual(still?.isStill, true)
        XCTAssertEqual(still?.isStock, true)
        XCTAssertEqual(still?.isRecording, false)
        XCTAssertEqual(video?.isStill, false)
        XCTAssertEqual(video?.isRecording, false, "a stock movie is never a MotionCam recording")
        XCTAssertEqual(video?.stock?.duration, 12.5)
        XCTAssertNil(still?.stock?.duration, "a still has no duration")
        XCTAssertEqual(still?.mtime, Int64(nine.timeIntervalSince1970) + 300, "dated by MediaStore's capture time")
        XCTAssertFalse(rows.contains { $0.name == "IMG_0001.jpg" }, "MotionCam's folder lists only recordings")
    }

    func testSourceFilterKeepsStockOutOfTheMotionCamView() {
        let rows = PhoneGallery.arrange(listing, stock: roll, includeStock: false)
        XCTAssertFalse(rows.contains(where: \.isStock))
        XCTAssertEqual(rows.filter(\.isClip).map(\.name),
                       ["260314_091000_VIDEO_23mm.mcraw", "260314_093000_VIDEO_23mm.mcraw"])
    }

    /// The Type filter: videos are every recording and the camera roll's movies; photos are its stills alone,
    /// and no folder, since a folder only holds recordings. It combines with the sources and the search.
    func testTypeFilterSplitsVideosFromPhotos() {
        func rows(_ media: PhoneGallery.Media, stock: Bool = true, hidden: Set<String> = [], query: String = "") -> [String] {
            PhoneGallery.arrange(listing, stock: roll, includeStock: stock, hidden: hidden, media: media, query: query).map(\.name)
        }
        XCTAssertEqual(rows(.photos), ["20260314_090500.jpg"])
        XCTAssertEqual(rows(.videos), ["Trip", "260314_091000_VIDEO_23mm.mcraw", "260314_093000_VIDEO_23mm.mcraw",
                                       "20260314_092000_awg3_logC3.mov"])
        XCTAssertEqual(Set(rows(.videos)).union(rows(.photos)), Set(rows(.all)), "nothing is in neither")
        XCTAssertTrue(Set(rows(.videos)).isDisjoint(with: rows(.photos)))
        XCTAssertEqual(rows(.photos, stock: false), [], "photos only come from the camera roll")
        XCTAssertEqual(rows(.videos, hidden: [root]), ["20260314_092000_awg3_logC3.mov"])
        XCTAssertEqual(rows(.photos, query: "0314_092"), [])
        let tally = PhoneGallery.tally(PhoneGallery.arrange(listing, stock: roll, includeStock: true))
        XCTAssertEqual(tally.videos, 3)
        XCTAssertEqual(tally.photos, 1)
    }

    /// MotionCam by the time in its name (the listing's mtimes here are deliberately out of order), stock by
    /// MediaStore's capture time: one timeline.
    func testShotSortInterleavesBothSourcesAndQueryFilters() {
        let rows = PhoneGallery.arrange(listing, stock: roll, includeStock: true, sort: .shot).filter(\.isClip)
        XCTAssertEqual(rows.map(\.name), ["20260314_090500.jpg", "260314_091000_VIDEO_23mm.mcraw",
                                          "20260314_092000_awg3_logC3.mov", "260314_093000_VIDEO_23mm.mcraw"])
        let found = PhoneGallery.arrange(listing, stock: roll, includeStock: true, query: "0905")
        XCTAssertEqual(found.map(\.name), ["20260314_090500.jpg"])
    }

    func testTallyKeepsMotionCamCountsMotionCamsOwn() {
        let mixed = PhoneGallery.arrange(listing, stock: roll, includeStock: true)
        let alone = PhoneGallery.arrange(listing, stock: roll, includeStock: false)
        let t = PhoneGallery.tally(mixed)
        XCTAssertEqual(t.motionCam, 2)
        XCTAssertEqual(t.motionCamBytes, 4_000)
        XCTAssertEqual(t.stockStills, 1)
        XCTAssertEqual(t.stockVideos, 1)
        XCTAssertEqual(t.stockBytes, 2_100)
        XCTAssertEqual(PhoneGallery.tally(alone).motionCam, t.motionCam, "stock never changes the MotionCam total")
        XCTAssertEqual(PhoneGallery.tally(alone).motionCamBytes, t.motionCamBytes)
    }

    /// "New since" counts MotionCam recordings against the last receipt; a stock item can never be one.
    func testNewSinceNeverCountsStockItems() {
        let receipt = OffloadReceipt(createdAt: Date(timeIntervalSince1970: 1_773_000_000), serial: "S", model: nil,
                                     source: root, destination: "/D", mode: .copy, hashVerified: false)
        let files = roll.map { AndroidOffload.RemoteFile(path: $0.remotePath, size: $0.size, mtime: 1_773_480_000) }
            + [AndroidOffload.RemoteFile(path: "\(root)/260314_091000_VIDEO_23mm.mcraw", size: 1_000, mtime: 1_773_480_600)]
        let fresh = AndroidOffload.newSince(files, receipt: receipt)
        XCTAssertEqual(fresh?.count, 1)
        XCTAssertEqual(fresh?.paths, ["\(root)/260314_091000_VIDEO_23mm.mcraw"])
    }

    // MARK: batches

    func testASelectionIsSplitBySource() throws {
        let rows = PhoneGallery.arrange(listing, stock: roll, includeStock: true).filter(\.isClip)
        let copy = PhoneGallery.batch(rows)
        XCTAssertEqual(copy.motionCam.map(\.path).sorted(), rows.filter(\.isRecording).map(\.path).sorted())
        XCTAssertEqual(copy.stock.map(\.displayName).sorted(), roll.map(\.displayName).sorted())
    }

    func testStockCopyResultIsNeverAPhoneDeletion() {
        let item = roll[0]
        let r = PhoneGallery.fileResult(.init(remotePath: item.remotePath, localPath: "/D/20260314/x.jpg", bytes: 100,
                                              outcome: .copied), item: item)
        XCTAssertFalse(r.phoneDeleted)
        XCTAssertEqual(r.outcome, .copied)
        XCTAssertEqual(r.sourceRoot, PhoneGallery.stockSource)
        XCTAssertEqual(r.size, item.size)
    }
}

/// Copy → index, end to end, through `scripts/fakeadb/adb` (a scratch "phone", synthetic MediaStore rows) into a
/// scratch destination and a scratch catalogue. Nothing here touches a real phone, the real library or ~/.mcvault.
final class PhoneGalleryCopyTests: XCTestCase {
    private var sandbox: URL!
    private var phone: URL { sandbox.appendingPathComponent("phone") }
    private var dest: URL { sandbox.appendingPathComponent("Footage") }
    private var log: URL { sandbox.appendingPathComponent("adb.log") }
    private let cam = "/storage/emulated/0/DCIM/Camera"

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-gallery-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: phone.appendingPathComponent("mediastore"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let adb = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/fakeadb/adb")
        guard FileManager.default.isExecutableFile(atPath: adb.path) else { throw XCTSkip("no scripts/fakeadb/adb") }
        setenv("MCVAULT_ADB", adb.path, 1)
        setenv("FAKE_ADB_ROOT", phone.path, 1)
        setenv("FAKE_ADB_LOG", log.path, 1)
    }

    override func tearDown() {
        for k in ["MCVAULT_ADB", "FAKE_ADB_ROOT", "FAKE_ADB_LOG"] { unsetenv(k) }
        try? FileManager.default.removeItem(at: sandbox)
    }

    private func jpeg(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.3, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let d = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(d, try XCTUnwrap(ctx.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(d))
    }

    private func movie(_ url: URL) throws {
        let ffmpeg = Tool.locate("ffmpeg")
        guard FileManager.default.isExecutableFile(atPath: ffmpeg) else { throw XCTSkip("no ffmpeg") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        for codec in [["-c:v", "libx264", "-pix_fmt", "yuv420p"], ["-c:v", "mpeg4"]] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ffmpeg)
            p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc=size=64x48:rate=30", "-t", "1"]
                + codec + ["-f", "mp4", url.path]
            try p.run(); p.waitUntilExit()
            if p.terminationStatus == 0 { return }
        }
        throw XCTSkip("ffmpeg could not write a test movie")
    }

    private func size(_ url: URL) -> Int64 { AndroidOffload.localSize(url) ?? 0 }

    /// A roll with one still and one video, taken on 14 March 2026 (UTC noon, so every time zone agrees).
    private func stage() throws -> (still: String, video: String) {
        let still = "\(cam)/20260314_120000.jpg", video = "\(cam)/20260314_120500.mp4"
        let stillURL = phone.appendingPathComponent(String(still.dropFirst()))
        let videoURL = phone.appendingPathComponent(String(video.dropFirst()))
        try jpeg(stillURL)
        try movie(videoURL)
        func row(_ path: String, _ bytes: Int64, mime: String, duration: Int?) -> String {
            var r = ["_id=1", "_data=\(path)", "display_name=\((path as NSString).lastPathComponent)",
                     "relative_path=DCIM/Camera/", "mime_type=\(mime)", "datetaken=1773489600000",
                     "date_added=1773489600", "_size=\(bytes)", "width=64", "height=48", "orientation=0",
                     "is_pending=0", "is_trashed=0", "owner_package_name=com.sec.android.app.camera",
                     "bucket_display_name=Camera"]
            if let duration { r.append("duration=\(duration)") }
            return r.joined(separator: "\t") + "\n"
        }
        try row(video, size(videoURL), mime: "video/mp4", duration: 1000)
            .write(to: phone.appendingPathComponent("mediastore/video.rows"), atomically: true, encoding: .utf8)
        try row(still, size(stillURL), mime: "image/jpeg", duration: nil)
            .write(to: phone.appendingPathComponent("mediastore/images.rows"), atomically: true, encoding: .utf8)
        return (still, video)
    }

    func testCopyFilesByDayAndIndexesStockRowsWithoutDuplicates() throws {
        let staged = try stage()
        let items = try StockCamera.list(serial: nil, timeout: 30).items
        XCTAssertEqual(items.count, 2)
        // A MotionCam clip already in the same day folder, as an offload would have left it.
        let day = try XCTUnwrap(DateFolderOrganiser.folderName(forTimestamp: 1_773_489_600))
        let mcraw = dest.appendingPathComponent("\(day)/260314_115900_VIDEO_23mm.mcraw")
        try FileManager.default.createDirectory(at: mcraw.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 3, count: 32).write(to: mcraw)

        let report = StockCamera.copy(items, to: dest, serial: nil)
        XCTAssertEqual(report.copied, 2, "\(report.results)")
        for r in report.results {
            let local = try XCTUnwrap(r.localPath)
            XCTAssertEqual((local as NSString).deletingLastPathComponent, dest.appendingPathComponent(day).path,
                           "the normal date folder, beside the MotionCam clip")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("Stock").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.path + staged.still), "the phone keeps its files")
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.path + staged.video))
        let calls = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        XCTAssertFalse(calls.contains("shell rm"), "nothing was deleted from the phone")

        let catalog = try Catalog(url: sandbox.appendingPathComponent("t.db"))
        let entries = StockCamera.indexEntries(for: report, items: items)
        let first = StockCamera.index(entries, into: catalog, device: "sm-s938b", renderPosters: false)
        XCTAssertEqual(first.failed.count, 0, "\(first.failed)")
        XCTAssertEqual(first.indexed.count, 2)
        let rows = try catalog.find(order: "id", limit: 10)
        XCTAssertEqual(rows.count, 2)
        XCTAssertTrue(rows.allSatisfy { $0.origin == .stockCamera })
        XCTAssertEqual(Set(rows.map(\.kind)), [.still, .movie])
        XCTAssertTrue(rows.allSatisfy { $0.sourceApp == "com.sec.android.app.camera" })
        XCTAssertTrue(rows.allSatisfy { $0.shotAt == 1_773_489_600 }, "dated by MediaStore")

        // A second copy finds both on disk; indexing again keeps one row each.
        let again = StockCamera.copy(items, to: dest, serial: nil)
        XCTAssertEqual(again.skipped, 2)
        let second = StockCamera.index(StockCamera.indexEntries(for: again, items: items), into: catalog,
                                       device: "sm-s938b", renderPosters: false)
        XCTAssertEqual(second.indexed.filter(\.isNew).count, 0)
        XCTAssertEqual(try catalog.find(limit: 10).count, 2, "re-index does not duplicate")

        // A scan of the destination adds the MotionCam clip's attempt and no stock row; nothing arbitrary.
        try jpeg(dest.appendingPathComponent("\(day)/holiday.jpg"))
        _ = Scanner.scan(roots: [dest], catalog: catalog)
        let after = try catalog.find(limit: 20)
        XCTAssertEqual(after.filter(\.isStock).count, 2, "the scan made no stock row")
        XCTAssertFalse(after.contains { $0.path.hasSuffix("holiday.jpg") }, "a dropped-in photo is never catalogued")
        // And stock-index's day-folder sweep picks only the marked files.
        let marked = StockCamera.Marker.listed(in: dest.appendingPathComponent(day))
        XCTAssertEqual(marked.sorted(), items.map(\.displayName).sorted())
    }
}
