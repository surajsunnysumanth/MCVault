import XCTest
@testable import MCRAWCore

/// The stock-camera source: MediaStore rows read against a known projection, filtered to what the phone's
/// own camera app wrote to `DCIM/Camera`, and copied — never moved — into `Stock/<day>/`. Every name and
/// number here is synthetic; nothing is read from a real phone.
final class StockCameraTests: XCTestCase {
    typealias S = StockCamera
    private let p = StockCamera.projection
    private let cam = "/storage/emulated/0/DCIM/Camera"

    /// A row as `content query` prints it, in projection order, with NULL for anything not given.
    private func line(_ n: Int, _ values: [String: String], projection: [String]? = nil) -> String {
        let cols = projection ?? p
        return "Row: \(n) " + cols.map { "\($0)=\(values[$0] ?? "NULL")" }.joined(separator: ", ")
    }

    private func video(_ name: String, owner: String? = "com.sec.android.app.camera", rel: String? = "DCIM/Camera/",
                       folder: String? = nil, mime: String = "video/mp4", duration: String = "21000",
                       taken: String = "1773480000000", size: String = "40000000", w: String = "3840",
                       h: String = "2160", pending: String = "0", trashed: String = "0") -> [String: String] {
        var r: [String: String] = [
            "_id": "101", "mime_type": mime, "duration": duration, "datetaken": taken, "date_added": "1773480001",
            "_size": size, "width": w, "height": h, "orientation": "90", "is_pending": pending, "is_trashed": trashed,
            "display_name": name, "_data": "\(folder ?? cam)/\(name)", "bucket_display_name": "Camera",
        ]
        if let owner { r["owner_package_name"] = owner }
        if let rel { r["relative_path"] = rel }
        return r
    }

    private func still(_ name: String, owner: String? = "com.sec.android.app.camera", rel: String? = "DCIM/Camera/",
                       folder: String? = nil, mime: String = "image/jpeg", taken: String = "1773470000000",
                       w: String = "4000", h: String = "3000") -> [String: String] {
        var r = video(name, owner: owner, rel: rel, folder: folder, mime: mime, duration: "0", taken: taken,
                      size: "3000000", w: w, h: h)
        r["duration"] = nil
        r["orientation"] = "0"
        return r
    }

    // MARK: parser

    func testParsesRowsAgainstTheProjection() throws {
        let out = [line(0, video("20260314_101512.mp4")), line(1, still("20260314_101900.jpg"))].joined(separator: "\n") + "\n"
        let rows = try S.parseContentQuery(out, projection: p)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0]["_data"], "\(cam)/20260314_101512.mp4")
        XCTAssertEqual(rows[0]["relative_path"], "DCIM/Camera/")
        XCTAssertEqual(rows[0]["owner_package_name"], "com.sec.android.app.camera")
        XCTAssertEqual(rows[1]["mime_type"], "image/jpeg")
        XCTAssertNil(rows[1]["duration"], "NULL is absent, not the string \"NULL\"")
    }

    func testCommasAndEqualsInANameDoNotSplitTheRow() throws {
        let tricky = "Beach, day=2, mime_type=video.mp4"
        let out = line(0, video(tricky))
        let rows = try S.parseContentQuery(out, projection: p)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0]["display_name"], tricky)
        XCTAssertEqual(rows[0]["_data"], "\(cam)/\(tricky)")
        XCTAssertEqual(rows[0]["mime_type"], "video/mp4")
    }

    func testANameThatSpellsTheNextColumnIsStillReadRight() throws {
        // `, _data=` inside the display name: only the split where `_data` ends with the name is consistent.
        let evil = "x, _data=y.jpg"
        let rows = try S.parseContentQuery(line(0, still(evil)), projection: p)
        XCTAssertEqual(rows[0]["display_name"], evil)
        XCTAssertEqual(rows[0]["_data"], "\(cam)/\(evil)")
    }

    func testColumnsInAnotherOrderAreStillRead() throws {
        let shuffled = p.reversed().map { $0 }
        let rows = try S.parseContentQuery(line(0, video("20260314_101512.mp4"), projection: shuffled), projection: p)
        XCTAssertEqual(rows[0]["duration"], "21000")
        XCTAssertEqual(rows[0]["display_name"], "20260314_101512.mp4")
    }

    func testNoResultIsEmptyNotAnError() throws {
        XCTAssertEqual(try S.parseContentQuery("No result found.\n", projection: p).count, 0)
    }

    func testProviderErrorIsAnError() {
        let out = "Error while accessing provider:media\njava.lang.SecurityException: Permission Denial: nope\n"
        XCTAssertThrowsError(try S.parseContentQuery(out, projection: p)) { error in
            guard case S.Failure.queryFailed = error else { return XCTFail("got \(error)") }
        }
    }

    func testMissingContentToolIsUnavailable() {
        XCTAssertThrowsError(try S.parseContentQuery("/system/bin/sh: content: not found\n", projection: p)) { error in
            guard case S.Failure.unavailable = error else { return XCTFail("got \(error)") }
        }
    }

    func testGarbageAndEmptyAnswersAreMalformed() {
        for out in ["Segmentation fault?\n", ""] {
            XCTAssertThrowsError(try S.parseContentQuery(out, projection: p)) { error in
                guard case S.Failure.malformed = error else { return XCTFail("got \(error) for \(out.debugDescription)") }
            }
        }
    }

    func testOneUnreadableRowFailsTheWholeListing() {
        let out = [line(0, video("a.mp4")), "Row: 1 _id=7, something=else"].joined(separator: "\n")
        XCTAssertThrowsError(try S.parseContentQuery(out, projection: p)) { error in
            guard case S.Failure.malformed = error else { return XCTFail("got \(error)") }
        }
    }

    func testNonNumericValueInANumberColumnIsNotAccepted() {
        var v = video("a.mp4"); v["_size"] = "big"
        XCTAssertThrowsError(try S.parseContentQuery(line(0, v), projection: p))
    }

    func testInvalidColumnIsRecognised() {
        XCTAssertEqual(S.invalidColumn(in: "java.lang.IllegalArgumentException: Invalid column date_taken\n\tat x"),
                       "date_taken")
        XCTAssertNil(S.invalidColumn(in: "Row: 0 _id=1"))
    }

    // MARK: filter

    private func listing(_ rows: [(S.Collection, [String: String])]) -> S.Listing { S.assemble(rows) }

    func testStockVideoAndStillsAreAcceptedWithTheirMetadata() throws {
        let l = listing([(.video, video("20260314_101512.mp4")), (.images, still("20260314_101900.jpg"))])
        XCTAssertEqual(l.items.count, 2)
        let v = try XCTUnwrap(l.items.first { $0.kind == .video })
        XCTAssertEqual(v.duration, 21)
        XCTAssertEqual(v.width, 3840); XCTAssertEqual(v.height, 2160); XCTAssertEqual(v.orientation, 90)
        XCTAssertTrue(v.isPortrait, "a 90° landscape frame is shown portrait")
        XCTAssertEqual(v.captureDate, Date(timeIntervalSince1970: 1_773_480_000))
        XCTAssertTrue(v.ownerConfident)
        XCTAssertEqual(S.ownerLabel(v.ownerPackage), "Samsung Camera")
        let s = try XCTUnwrap(l.items.first { $0.kind == .still })
        XCTAssertNil(s.duration)
        XCTAssertEqual(l.videos, 1); XCTAssertEqual(l.stills, 1)
    }

    func testScreenshotsAndOtherAppsAreLeftOut() {
        let l = listing([
            (.images, still("Screenshot_20260314.png", owner: "com.android.systemui", rel: "DCIM/Screenshots/",
                            folder: "/storage/emulated/0/DCIM/Screenshots", mime: "image/png")),
            (.images, still("IMG-WA0001.jpg", owner: "com.whatsapp")),                       // in DCIM/Camera, wrong app
            (.video, video("A001.mov", owner: "com.blackmagic.camera", rel: "DCIM/Blackmagic Camera/",
                           folder: "/storage/emulated/0/DCIM/Blackmagic Camera")),
            (.images, still("raw.dng", rel: "DCIM/Camera/Raw/", folder: "\(cam)/Raw")),       // a subfolder
            (.images, still("ok.jpg")),
        ])
        XCTAssertEqual(l.items.map(\.displayName), ["ok.jpg"])
        XCTAssertEqual(l.excluded[.notCameraFolder], 3)
        XCTAssertEqual(l.excluded[.otherApp], 1)
    }

    func testMotionCamIsNeverStockMedia() {
        let l = listing([
            // MotionCam registers its DCIM .mov files as video/mp4: a MIME or extension rule would take them.
            (.video, video("261205_101512_VIDEO_23mm_LogC3_ARRI-WG3.mov", owner: "com.motioncam.pro",
                           rel: "DCIM/MotionCam/", folder: "/storage/emulated/0/DCIM/MotionCam")),
            // Even in DCIM/Camera, with a camera MIME, MotionCam's owner wins.
            (.video, video("20260314_120000.mp4", owner: "com.motioncam.pro")),
            (.images, still("261205_101900.dng", owner: "com.motioncam.pro", rel: "DCIM/MotionCam/",
                            folder: "/storage/emulated/0/DCIM/MotionCam", mime: "image/x-adobe-dng")),
        ])
        XCTAssertTrue(l.items.isEmpty)
        XCTAssertEqual(l.excluded[.motionCam], 3)
    }

    func testPendingAndTrashedAreLeftOut() {
        let l = listing([
            (.video, video("half.mp4", pending: "1")),
            (.images, { var s = still("gone.jpg"); s["is_trashed"] = "1"; return s }()),
            (.video, video("ok.mp4")),
        ])
        XCTAssertEqual(l.items.map(\.displayName), ["ok.mp4"])
        XCTAssertEqual(l.excluded[.pending], 1)
        XCTAssertEqual(l.excluded[.trashed], 1)
    }

    func testNonCameraMimeAndEmptyMediaAreLeftOut() {
        let l = listing([
            (.video, video("blob.bin", mime: "application/octet-stream")),
            (.images, still("clip.mp4", mime: "video/mp4")),          // a video in the images collection
            (.video, video("zero.mp4", duration: "0")),
            (.video, { var v = video("nodur.mp4"); v["duration"] = nil; return v }()),
            (.images, still("flat.jpg", w: "0")),
        ])
        XCTAssertTrue(l.items.isEmpty)
        XCTAssertEqual(l.excluded[.notMedia], 2)
        XCTAssertEqual(l.excluded[.noDuration], 2)
        XCTAssertEqual(l.excluded[.noDimensions], 1)
    }

    func testNoOwnerIsAcceptedOnThePathButNotConfident() throws {
        let l = listing([(.video, video("old.mp4", owner: nil))])
        let item = try XCTUnwrap(l.items.first)
        XCTAssertFalse(item.ownerConfident)
        XCTAssertEqual(S.ownerLabel(item.ownerPackage), "Unknown app")
    }

    func testConfigurablePackages() {
        let rows: [(S.Collection, [String: String])] = [(.images, still("a.jpg", owner: "com.example.cam"))]
        XCTAssertTrue(S.assemble(rows).items.isEmpty)
        XCTAssertEqual(S.assemble(rows, packages: ["com.example.cam"]).items.count, 1)
        XCTAssertTrue(S.assemble([(.images, still("m.jpg", owner: "com.motioncam.pro"))],
                                 packages: ["com.motioncam.pro"]).items.isEmpty,
                      "MotionCam is refused even if someone lists it")
    }

    func testSortedByCaptureDateAndDeduplicated() {
        var undated = still("c.jpg"); undated["datetaken"] = nil; undated["date_added"] = nil
        let l = listing([
            (.images, still("b.jpg", taken: "1773490000000")),
            (.video, video("a.mp4", taken: "1773480000000")),
            (.images, undated),
            (.images, still("b.jpg", taken: "1773490000000")),
        ])
        XCTAssertEqual(l.items.map(\.displayName), ["a.mp4", "b.jpg", "c.jpg"])
    }

    func testLegacyPathRuleWithoutRelativePath() {
        XCTAssertTrue(S.isCameraDataPath("/storage/emulated/0/DCIM/Camera/a.jpg", bucket: "Camera"))
        XCTAssertTrue(S.isCameraDataPath("/sdcard/DCIM/Camera/a.jpg", bucket: nil))
        XCTAssertFalse(S.isCameraDataPath("/sdcard/Pictures/Camera/a.jpg", bucket: "Camera"))
        XCTAssertFalse(S.isCameraDataPath("/sdcard/DCIM/Screenshots/a.png", bucket: "Screenshots"))
        XCTAssertTrue(S.isCameraRelativePath("DCIM/Camera"))
        XCTAssertTrue(S.isCameraRelativePath("DCIM/Camera/"))
        XCTAssertFalse(S.isCameraRelativePath("DCIM/Camera/Raw/"))
    }

    // MARK: querying, with the phone replaced by a closure

    func testOldAndroidDropsUnknownColumnsAndSaysItIsDegraded() throws {
        let absent: Set<String> = ["relative_path", "owner_package_name", "is_pending", "is_trashed"]
        var commands: [String] = []
        let listing = try S.list { command in
            commands.append(command)
            if let bad = absent.first(where: { command.contains($0) }) {
                return "Error while accessing provider:media\njava.lang.IllegalArgumentException: Invalid column \(bad)\n"
            }
            let proj = S.projection.filter { !absent.contains($0) }
            return command.contains("/video/")
                ? self.line(0, self.video("20260314_101512.mp4", owner: nil, rel: nil), projection: proj)
                : "No result found.\n"
        }
        XCTAssertTrue(listing.degraded)
        XCTAssertEqual(Set(listing.missingColumns), absent)
        XCTAssertEqual(listing.items.count, 1)
        XCTAssertFalse(listing.items[0].ownerConfident)
        XCTAssertTrue(commands.last?.contains("_data LIKE") == true, "without relative_path the where clause uses _data")
    }

    func testARequiredColumnMissingIsAnErrorNotAShortList() {
        XCTAssertThrowsError(try S.list { _ in
            "Error while accessing provider:media\njava.lang.IllegalArgumentException: Invalid column _size\n"
        }) { error in
            guard case S.Failure.unsupported = error else { return XCTFail("got \(error)") }
        }
    }

    func testQueryCommandIsQuotedForThePhoneShell() {
        let c = S.queryCommand(.video, projection: S.projection)
        XCTAssertTrue(c.hasPrefix("content query --uri 'content://media/external/video/media' --projection '_id:"))
        XCTAssertTrue(c.contains("--where 'relative_path LIKE '\\''DCIM/Camera%'\\'''"))
        XCTAssertTrue(c.hasSuffix(" 2>&1"))
    }

    // MARK: copy targets

    /// The destination's own day folder — `<destination>/<yyyyMMdd>/<name>` — never a `Stock/` root.
    func testTargetIsTheNormalDateFolder() throws {
        let item = S.StockItem(remotePath: "\(cam)/IMG_4411.mp4", displayName: "IMG_4411.mp4",
                               size: 10, captureDate: Date(timeIntervalSince1970: 1_773_480_000), duration: 1,
                               width: 1, height: 1, orientation: nil, mime: "video/mp4",
                               ownerPackage: nil, kind: .video, ownerConfident: false)
        let utc = TimeZone(identifier: "UTC")!
        XCTAssertEqual(S.dayFolder(for: item, timeZone: utc), "20260314", "MediaStore's datetaken, not the name")
        let dest = URL(fileURLWithPath: "/tmp/mcv-no-such-dest-\(UUID().uuidString)")
        XCTAssertEqual(S.target(for: item, in: dest, timeZone: utc)?.path, dest.path + "/20260314/IMG_4411.mp4")
        XCTAssertFalse(S.target(for: item, in: dest, timeZone: utc)!.path.contains("/Stock/"))
        // No capture date: the date in the name.
        let undated = S.StockItem(remotePath: "\(cam)/20251130_080000.jpg", displayName: "20251130_080000.jpg",
                                  size: 1, captureDate: nil, duration: nil, width: 1, height: 1, orientation: nil,
                                  mime: "image/jpeg", ownerPackage: nil, kind: .still, ownerConfident: false)
        XCTAssertEqual(S.dayFolder(for: undated), "20251130")
        XCTAssertEqual(S.target(for: undated, in: dest)?.path, dest.path + "/20251130/20251130_080000.jpg")
        // Neither: Undated, beside the day folders.
        let lost = S.StockItem(remotePath: "\(cam)/IMG_0001.jpg", displayName: "IMG_0001.jpg", size: 1, captureDate: nil,
                               duration: nil, width: 1, height: 1, orientation: nil, mime: "image/jpeg",
                               ownerPackage: nil, kind: .still, ownerConfident: false)
        XCTAssertEqual(S.target(for: lost, in: dest)?.path, dest.path + "/Undated/IMG_0001.jpg")
        // A name that tries to climb out falls back to the path's own last component.
        let sneaky = S.StockItem(remotePath: "\(cam)/real.jpg", displayName: "..", size: 1, captureDate: nil,
                                 duration: nil, width: 1, height: 1, orientation: nil, mime: "image/jpeg",
                                 ownerPackage: nil, kind: .still, ownerConfident: false)
        XCTAssertEqual(S.safeFileName(sneaky), "real.jpg")
    }

    /// A day that already has a project folder keeps collecting it — the same `DateFolderOrganiser` rule a
    /// MotionCam offload follows.
    func testTargetJoinsTheDaysProjectFolder() throws {
        let dest = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-stock-proj-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dest) }
        try FileManager.default.createDirectory(at: dest.appendingPathComponent("20260314 - Coast"),
                                                withIntermediateDirectories: true)
        let item = S.StockItem(remotePath: "\(cam)/a.jpg", displayName: "a.jpg", size: 1,
                               captureDate: Date(timeIntervalSince1970: 1_773_480_000), duration: nil, width: 1,
                               height: 1, orientation: nil, mime: "image/jpeg", ownerPackage: nil, kind: .still,
                               ownerConfident: false)
        XCTAssertEqual(S.target(for: item, in: dest, timeZone: TimeZone(identifier: "UTC")!)?.path,
                       dest.path + "/20260314 - Coast/a.jpg")
    }
}

/// The same source driven end to end through `scripts/fakeadb/adb`, whose `content` answers from a fixture
/// and whose `pull` copies from a scratch "phone". Nothing here touches a real phone.
final class StockCameraFakeADBTests: XCTestCase {
    typealias S = StockCamera
    private var sandbox: URL!
    private var phone: URL { sandbox.appendingPathComponent("phone") }
    private var dest: URL { sandbox.appendingPathComponent("dest") }
    private var log: URL { sandbox.appendingPathComponent("adb.log") }
    private let cam = "/storage/emulated/0/DCIM/Camera"

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-stock-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: phone.appendingPathComponent("mediastore"), withIntermediateDirectories: true)
        let adb = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/fakeadb/adb")
        guard FileManager.default.isExecutableFile(atPath: adb.path) else {
            throw XCTSkip("scripts/fakeadb/adb not found at \(adb.path)")
        }
        setenv("MCVAULT_ADB", adb.path, 1)
        setenv("FAKE_ADB_ROOT", phone.path, 1)
        setenv("FAKE_ADB_LOG", log.path, 1)
    }

    override func tearDown() {
        for k in ["MCVAULT_ADB", "FAKE_ADB_ROOT", "FAKE_ADB_LOG", "FAKE_ADB_CONTENT_MISSING",
                  "FAKE_ADB_CONTENT_GARBAGE", "FAKE_ADB_TRUNCATE_PULL", "FAKE_ADB_FAIL_PULL"] { unsetenv(k) }
        try? FileManager.default.removeItem(at: sandbox)
    }

    /// A file on the fake phone at `remote` (an absolute phone path), and its MediaStore row.
    @discardableResult
    private func put(_ remote: String, bytes: Int, fill: UInt8 = 7) throws -> Int {
        let local = phone.appendingPathComponent(String(remote.dropFirst()))
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: fill, count: bytes).write(to: local)
        return bytes
    }

    private func rows(_ kind: String, _ rows: [[String: String]]) throws {
        let text = rows.map { r in r.map { "\($0.key)=\($0.value)" }.joined(separator: "\t") }.joined(separator: "\n") + "\n"
        try text.write(to: phone.appendingPathComponent("mediastore/\(kind).rows"), atomically: true, encoding: .utf8)
    }

    private func row(_ path: String, size: Int, mime: String, owner: String?, rel: String, duration: Int? = nil,
                     taken: Int64 = 1_773_480_000_000) -> [String: String] {
        var r: [String: String] = [
            "_id": "1", "_data": path, "display_name": (path as NSString).lastPathComponent, "relative_path": rel,
            "mime_type": mime, "datetaken": "\(taken)", "date_added": "\(taken / 1000)", "_size": "\(size)",
            "width": "1920", "height": "1080", "orientation": "0", "is_pending": "0", "is_trashed": "0",
            "bucket_display_name": (rel as NSString).lastPathComponent,
        ]
        if let owner { r["owner_package_name"] = owner }
        if let duration { r["duration"] = "\(duration)" }
        return r
    }

    /// A camera roll with two stock videos (one with a comma in its name), a stock still, a screenshot and a
    /// MotionCam DCIM movie — only the three stock items may come back.
    private func stage() throws {
        let v1 = "\(cam)/20260314_101512.mp4", v2 = "\(cam)/Trip, day=2.mp4", s1 = "\(cam)/20260314_101900.jpg"
        let mc = "/storage/emulated/0/DCIM/MotionCam/261205_101512_VIDEO_23mm_LogC3_ARRI-WG3.mov"
        let shot = "/storage/emulated/0/DCIM/Screenshots/Screenshot_20260314.png"
        try put(v1, bytes: 300, fill: 1); try put(v2, bytes: 200, fill: 2); try put(s1, bytes: 50, fill: 3)
        try put(mc, bytes: 400, fill: 4); try put(shot, bytes: 20, fill: 5)
        let samsung = "com.sec.android.app.camera"
        try rows("video", [
            row(v1, size: 300, mime: "video/mp4", owner: samsung, rel: "DCIM/Camera/", duration: 21000),
            row(v2, size: 200, mime: "video/mp4", owner: samsung, rel: "DCIM/Camera/", duration: 4000,
                taken: 1_773_490_000_000),
            row(mc, size: 400, mime: "video/mp4", owner: "com.motioncam.pro", rel: "DCIM/MotionCam/", duration: 9000),
        ])
        try rows("images", [
            row(s1, size: 50, mime: "image/jpeg", owner: samsung, rel: "DCIM/Camera/", taken: 1_773_485_000_000),
            row(shot, size: 20, mime: "image/png", owner: "com.android.systemui", rel: "DCIM/Screenshots/"),
        ])
    }

    func testListThroughFakeADB() throws {
        try stage()
        let l = try S.list(serial: nil, timeout: 30)
        XCTAssertFalse(l.degraded)
        XCTAssertEqual(l.items.map(\.displayName), ["20260314_101512.mp4", "20260314_101900.jpg", "Trip, day=2.mp4"])
        XCTAssertEqual(l.items.map(\.kind), [.video, .still, .video])
        XCTAssertEqual(l.excluded[.motionCam], 1)
        XCTAssertEqual(l.excluded[.notCameraFolder], 1)
    }

    func testOldAndroidThroughFakeADB() throws {
        try stage()
        setenv("FAKE_ADB_CONTENT_MISSING", "relative_path,owner_package_name,is_pending,is_trashed", 1)
        let l = try S.list(serial: nil, timeout: 30)
        XCTAssertTrue(l.degraded)
        // Without an owner the MotionCam movie is still out — it is not in DCIM/Camera.
        XCTAssertEqual(l.items.count, 3)
        XCTAssertTrue(l.items.allSatisfy { !$0.ownerConfident })
    }

    func testGarbageFromThePhoneIsAnError() throws {
        try stage()
        setenv("FAKE_ADB_CONTENT_GARBAGE", "1", 1)
        XCTAssertThrowsError(try S.list(serial: nil, timeout: 30)) { error in
            guard case S.Failure.malformed = error else { return XCTFail("got \(error)") }
        }
    }

    func testCopyFilesIntoTheDateFolderAndNeverTouchesThePhone() throws {
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        var finished: [Int] = []
        let report = S.copy(items, to: dest, serial: nil, fileFinished: { i, _ in finished.append(i) })
        XCTAssertEqual(report.copied, 3)
        XCTAssertEqual(report.failed, 0)
        XCTAssertEqual(report.bytes, 550)
        XCTAssertEqual(finished, [0, 1, 2])
        for item in items {
            let day = S.dayFolder(for: item)
            let local = dest.appendingPathComponent("\(day)/\(item.displayName)")
            XCTAssertEqual(AndroidOffload.localSize(local), item.size, local.path)
            XCTAssertTrue(FileManager.default.fileExists(atPath: phone.path + item.remotePath), "phone copy kept")
            // The marker vouches for it, with MediaStore's owner and capture time.
            XCTAssertTrue(S.isStockPath(local.path), local.path)
            XCTAssertEqual(S.Marker.item(forFile: local.path)?.ownerPackage, "com.sec.android.app.camera")
            XCTAssertEqual(S.Marker.item(forFile: local.path)?.captureDate, item.captureDate)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("Stock").path),
                       "no Stock/ root is made")
        let leftovers = try FileManager.default.subpathsOfDirectory(atPath: dest.path).filter { $0.contains("mcvault-part") }
        XCTAssertEqual(leftovers, [])
        let calls = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        XCTAssertFalse(calls.contains("shell rm"), "no delete was ever sent to the phone")
        XCTAssertFalse(calls.contains("pull /storage/emulated/0/DCIM/MotionCam"), "MotionCam was not pulled")

        // Again: everything is already on disk at its size.
        let again = S.copy(items, to: dest, serial: nil)
        XCTAssertEqual(again.skipped, 3)
        XCTAssertEqual(again.copied, 0)
    }

    func testShortPullFailsAndLeavesNothingUnderEitherName() throws {
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        setenv("FAKE_ADB_TRUNCATE_PULL", "101512.mp4", 1)
        let report = S.copy(items, to: dest, serial: nil)
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.copied, 2)
        let bad = items.first { $0.displayName == "20260314_101512.mp4" }!
        let target = S.target(for: bad, in: dest)!
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        let part = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).mcvault-part")
        XCTAssertFalse(FileManager.default.fileExists(atPath: part.path))
        XCTAssertTrue(report.results[0].note?.contains("5 of 300") == true, report.results[0].note ?? "")
    }

    func testADifferentFileAtTheNameIsLeftAlone() throws {
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        let target = S.target(for: items[0], in: dest)!
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 9, count: 12).write(to: target)
        let report = S.copy([items[0]], to: dest, serial: nil)
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(AndroidOffload.localSize(target), 12, "the existing file is untouched")
    }

    func testStopBetweenFiles() throws {
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        var count = 0
        let report = S.copy(items, to: dest, serial: nil, shouldStop: { count += 1; return count > 1 })
        XCTAssertTrue(report.stopped)
        XCTAssertEqual(report.results.count, 1)
        XCTAssertEqual(report.copied, 1)
    }

    // MARK: Offload

    private func onPhone(_ item: S.StockItem) -> Bool { FileManager.default.fileExists(atPath: phone.path + item.remotePath) }
    private func local(_ item: S.StockItem) -> URL { dest.appendingPathComponent("\(S.dayFolder(for: item))/\(item.displayName)") }
    private func parts() -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: dest.path)) ?? []).filter { $0.contains("mcvault-part") }
    }

    func testOffloadRemovesOnlyTheVerifiedItems() throws {
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        let report = S.copy(items, to: dest, serial: nil, mode: .offload)
        XCTAssertEqual([report.copied, report.deleted, report.failed], [3, 3, 0], "\(report.results)")
        for item in items {
            XCTAssertFalse(onPhone(item), "\(item.displayName) is gone, odd names included")
            XCTAssertEqual(AndroidOffload.localSize(local(item)), item.size)
            XCTAssertTrue(S.isStockPath(local(item).path))
        }
        XCTAssertTrue(report.results.allSatisfy { AndroidOffload.isMD5($0.md5 ?? "") })
        for kept in ["DCIM/MotionCam/261205_101512_VIDEO_23mm_LogC3_ARRI-WG3.mov", "DCIM/Screenshots/Screenshot_20260314.png"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: phone.path + "/storage/emulated/0/" + kept), kept)
        }
        XCTAssertEqual(parts(), [])
    }

    func testOffloadKeepsWhateverDoesNotVerify() throws {
        defer { unsetenv("FAKE_ADB_CORRUPT_MD5") }
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        for fault in ["FAKE_ADB_CORRUPT_MD5", "FAKE_ADB_TRUNCATE_PULL", "FAKE_ADB_FAIL_PULL"] {
            setenv(fault, "DCIM/Camera", 1)
            let report = S.copy(items, to: dest, serial: nil, mode: .offload)
            unsetenv(fault)
            XCTAssertEqual([report.failed, report.deleted], [3, 0], fault)
            XCTAssertTrue(items.allSatisfy(onPhone), fault)
            XCTAssertTrue(items.allSatisfy { AndroidOffload.localSize(local($0)) == nil }, "\(fault): nothing half-copied is left")
            XCTAssertEqual(parts(), [], fault)
        }
        XCTAssertFalse(try String(contentsOf: log, encoding: .utf8).contains("shell rm"))
    }

    func testOffloadComparesWhatIsAlreadyOnDisk() throws {
        try stage()
        let items = try S.list(serial: nil, timeout: 30).items
        XCTAssertEqual(S.copy(items, to: dest, serial: nil).copied, 3)
        // Same name and size, other bytes; and same name, other size. Neither may cost the phone its file.
        try Data(repeating: 9, count: Int(items[0].size)).write(to: local(items[0]))
        try Data(repeating: 9, count: 3).write(to: local(items[1]))
        let report = S.copy(items, to: dest, serial: nil, mode: .offload)
        XCTAssertEqual([report.copied, report.deleted, report.failed], [1, 1, 2], "\(report.results)")
        XCTAssertEqual(items.map(onPhone), [true, true, false])
        XCTAssertEqual(try Data(contentsOf: local(items[0])).first, 9, "the file on disk is left alone")
        XCTAssertEqual(AndroidOffload.localSize(local(items[1])), 3)
        XCTAssertEqual(S.bytesNeeded([items[2]], destination: dest), 0)
        XCTAssertEqual(S.bytesNeeded([items[2]], destination: dest, mode: .offload), items[2].size, "pulled again to verify")
    }

    func testAStockOnlyReceiptDoesNotMoveMotionCamsHistoryOn() {
        func receipt(_ at: TimeInterval, _ root: String) -> OffloadReceipt {
            OffloadReceipt(createdAt: Date(timeIntervalSince1970: at), serial: "X", model: nil, source: "/s", destination: "/D",
                           mode: .offload, hashVerified: true,
                           clips: [.init(remotePath: "/s/a", localPath: "/D/a", size: 1, outcome: .copied, phoneDeleted: true, sourceRoot: root)])
        }
        let clips = receipt(100, "/sdcard/DCIM/MotionCam"), roll = receipt(200, PhoneGallery.stockSource)
        XCTAssertEqual(ReceiptStore.newest(for: "X", in: [clips, roll]), clips)
        XCTAssertNil(ReceiptStore.newest(for: "X", in: [roll]))
    }
}
