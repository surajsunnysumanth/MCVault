import XCTest
@testable import MCRAWCore

/// Footage from the Blackmagic Camera app: found by name and proven by metadata, described by its own tags,
/// and Samsung Log graded on Samsung's published curve.
final class BlackmagicCameraTests: XCTestCase {
    private let clipName = "S25 Ultra001_11240958_C001.mp4"
    private var sandbox: URL!

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-bmd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: sandbox) }

    // MARK: names

    func testNames() {
        for good in [clipName, "A001_09151230_C001.mov", "A001_09151230_C012 (1).MP4"] {
            XCTAssertTrue(BlackmagicCamera.recognise(filename: good), good)
            XCTAssertTrue(AndroidOffload.isRecording(named: good), good)
        }
        for bad in ["20251227 - Visit (1).mp4", "Screenrecord.mp4", "A001_13151230_C001.mov", "A001_09152530_C001.mov",
                    "S25 Ultra001_11240958_C001.jpg", "261129_172249_VIDEO_117mm_LogC3_ARRI-WG3.mov"] {
            XCTAssertFalse(BlackmagicCamera.recognise(filename: bad), bad)
        }
        XCTAssertFalse(BlackmagicCamera.recognise(path: "/x/Proxy/" + clipName), "a proxy is not the recording")
        let listing = "5 1764422369 /sdcard/DCIM/Blackmagic Camera/\(clipName)\n5 1764422369 /sdcard/DCIM/Blackmagic Camera/Proxy/\(clipName)\n"
        XCTAssertEqual(AndroidOffload.parseStat(listing).map(\.name), [clipName])
        XCTAssertEqual(AndroidOffload.parseStat(listing).first?.path, "/sdcard/DCIM/Blackmagic Camera/\(clipName)")
    }

    /// The name has a month and a day but no year: the file's date supplies it.
    func testTheYearComesFromTheFile() throws {
        func at(_ y: Int, _ m: Int, _ d: Int) -> TimeInterval {
            Calendar(identifier: .gregorian).date(from: DateComponents(year: y, month: m, day: d, hour: 12))!.timeIntervalSince1970
        }
        XCTAssertEqual(BlackmagicCamera.day(forFileName: clipName, writtenAt: at(2026, 11, 24)), "20261124")
        XCTAssertEqual(BlackmagicCamera.day(forFileName: "A001_12312359_C001.mp4", writtenAt: at(2027, 1, 1)), "20261231")
        XCTAssertNil(BlackmagicCamera.day(forFileName: "A001_02300000_C001.mp4", writtenAt: at(2026, 3, 3)))
        XCTAssertNil(BlackmagicCamera.day(forFileName: "holiday.mp4", writtenAt: at(2026, 3, 3)))
    }

    // MARK: colour

    private func colour(_ t: [String: String]) -> DirectLog.Recording {
        BlackmagicCamera.colour(tags: Dictionary(uniqueKeysWithValues: t.map {
            ($0.key.contains("samsung.android") ? $0.key : "com.blackmagic-design.camera." + $0.key, $0.value)
        }))
    }

    func testColourComesFromTheTags() {
        let samsung = colour(["gamma": "Vendor Log HDR", "manufacturer": "samsung", "video.colorTransfer": "HLG",
                              "video.colorStandard": "BT2020",
                              "com.samsung.android.logvideo": "track_ID=1, version=V1.0, gamut=BT.2020"])
        XCTAssertEqual(samsung.transfer, "Samsung Log")
        XCTAssertEqual(samsung.colorSpace, "BT.2020")
        XCTAssertEqual(DirectLogCST.profile(colorSpace: samsung.colorSpace, transfer: samsung.transfer), .samsungLog)

        let other = colour(["gamma": "Vendor Log HDR", "manufacturer": "xiaomi", "video.colorTransfer": "HLG"])
        XCTAssertEqual(other.transfer, "Xiaomi Log")
        XCTAssertNil(DirectLogCST.profile(colorSpace: other.colorSpace, transfer: other.transfer), "never guessed at")

        XCTAssertEqual(colour(["gamma": "Apple Log"]).transfer, "Apple Log")
        XCTAssertEqual(colour(["video.colorTransfer": "HLG", "video.colorStandard": "BT2020"]).transfer, "HLG")
        XCTAssertEqual(colour(["gamma": "Rec.709"]).transfer, "BT.709")
    }

    /// Entries of Samsung's "Samsung Log to Linear 1DLUT v1.0" (4096 rows).
    func testSamsungLogMatchesSamsungsTable() {
        let curve = DirectLogCST.LogCurve.samsungLog
        for (v, lin) in [(0.0, -0.050002813497), (4094.0 / 4095, 11.973986066274), (1.0, 12.0)] {
            XCTAssertEqual(curve.toLinear(v), lin, accuracy: 2e-5)
        }
        XCTAssertEqual(curve.toLinear(1.0 / 4095), -0.049823409934, accuracy: 1e-9)
        XCTAssertEqual(curve.toLinear(9.0 / 4095), -0.048405388, accuracy: 1e-6)
        // Continuous at the break, rising everywhere, and its own inverse.
        XCTAssertEqual(curve.fromLinear(0.01 - 1e-9), curve.fromLinear(0.01 + 1e-9), accuracy: 2e-5)
        var last = -1.0
        for i in 0 ... 1000 {
            let x = curve.toLinear(Double(i) / 1000)
            XCTAssertGreaterThan(x, last); last = x
            XCTAssertEqual(curve.fromLinear(x), Double(i) / 1000, accuracy: 2e-5)
        }
    }

    // MARK: files

    /// A two-second movie the way the app writes one: its keys, a timecode track, and sound that outlasts the picture.
    private func record(_ file: String, tags: [String: String]) throws -> URL {
        let url = sandbox.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Tool.locate("ffmpeg"))
        guard FileManager.default.isExecutableFile(atPath: p.executableURL!.path) else { throw XCTSkip("no ffmpeg") }
        p.arguments = ["-v", "error", "-y", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=24:d=2",
                       "-f", "lavfi", "-i", "sine=r=48000:d=2.2", "-c:v", "mpeg4", "-c:a", "aac",
                       "-timecode", "09:58:57:00",
                       "-movflags", "use_metadata_tags"]
            + tags.flatMap { ["-metadata", "\($0.key)=\($0.value)"] } + [url.path]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
        return url
    }

    private let appTags = [
        "com.blackmagic-design.camera.gamma": "Vendor Log HDR",
        "com.blackmagic-design.camera.manufacturer": "samsung",
        "com.blackmagic-design.camera.iso": "260",
        "com.blackmagic-design.camera.aperture": "f1.7",
        "com.blackmagic-design.camera.lensType": "samsung SM-S938B 22mm",
        "com.blackmagic-design.camera.dateRecorded": "2026-11-24T09:58:57+0530",
        "com.blackmagic-design.shutterSpeed": "1 / 50.0",
        "com.samsung.android.logvideo": "track_ID=1, version=V1.0, gamut=BT.2020",
    ]

    func testScanFindsAndDescribesTheAppsClipsOnly() throws {
        let url = try record(clipName, tags: appTags)
        _ = try record("Proxy/" + clipName, tags: appTags)
        _ = try record("A001_09151230_C001.mov", tags: ["title": "a render that borrowed a camera name"])
        _ = try record("holiday.mp4", tags: [:])
        let found = Scanner.discover(roots: [sandbox]).map(\.lastPathComponent)
        XCTAssertEqual(found, [clipName])

        let clip = try Scanner.indexOne(url: url).clip
        XCTAssertEqual(clip.format, .blackmagic)
        XCTAssertEqual(clip.logProfile, .samsungLog)
        XCTAssertTrue(clip.canDevelop)
        XCTAssertEqual(clip.colourBadge, "BT.2020 · Samsung Log")
        XCTAssertEqual(clip.iso, 260)
        XCTAssertEqual(clip.aperture, 1.7)
        XCTAssertEqual(clip.lensMM, 22)
        XCTAssertEqual(clip.deviceModel, "SM-S938B")
        XCTAssertEqual(try XCTUnwrap(clip.exposureNs), 2e7, accuracy: 1)
        XCTAssertEqual(clip.shotAt, 1_795_494_537)
        XCTAssertEqual(clip.fps, 24)
        XCTAssertEqual(clip.numFrames, 48)
        XCTAssertEqual(try XCTUnwrap(clip.durationS), 2, accuracy: 1e-9)
        XCTAssertEqual(clip.gradeKey, "blackmagic-\(clipName)-\(clip.fileSize)")

        // The origin survives the catalogue.
        let cat = try Catalog(url: sandbox.appendingPathComponent("c.db"))
        _ = Scanner.scan(roots: [sandbox], catalog: cat)
        let stored = try XCTUnwrap(cat.find(limit: 10).first)
        XCTAssertEqual(stored.format, .blackmagic)
        XCTAssertEqual(stored.logProfile, .samsungLog)
    }

    /// Listed, copied and filed by day from the phone, beside MotionCam's own folder.
    func testPhoneCopyFilesByDay() throws {
        let adb = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/fakeadb/adb")
        guard FileManager.default.isExecutableFile(atPath: adb.path) else { throw XCTSkip("no fakeadb") }
        let phone = sandbox.appendingPathComponent("phone")
        setenv("MCVAULT_ADB", adb.path, 1); setenv("FAKE_ADB_ROOT", phone.path, 1)
        defer { unsetenv("MCVAULT_ADB"); unsetenv("FAKE_ADB_ROOT") }
        let folder = "/sdcard/DCIM/Blackmagic Camera"
        for (path, n) in [("\(folder)/\(clipName)", 300), ("\(folder)/Proxy/\(clipName)", 20),
                          ("/sdcard/DCIM/MotionCam/261205_101512_VIDEO_23mm.mcraw", 200)] {
            let u = phone.appendingPathComponent(String(path.dropFirst()))
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 7, count: n).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_795_494_600)], ofItemAtPath: u.path)
        }
        let roots = AndroidOffload.discoverSources()
        XCTAssertEqual(roots, ["/sdcard/DCIM/MotionCam", folder])
        let files = AndroidOffload.list(roots: roots).files.filter { $0.path.hasPrefix(folder) }
        XCTAssertEqual(files.map(\.name), [clipName])
        let dest = sandbox.appendingPathComponent("dest")
        let report = AndroidOffload.transfer(files, sourceRoots: roots, to: dest, mode: .copy, verifyHash: true)
        XCTAssertEqual(report.copied, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("20261124/\(clipName)").path),
                      "\(report.destinations)")
    }

    func testSourceNamesAndHiddenSources() {
        typealias A = AndroidOffload
        let mc = "/sdcard/DCIM/MotionCam", docs = "/sdcard/Documents/MotionCam", bm = "/sdcard/DCIM/Blackmagic Camera"
        func names(_ r: [String]) -> [String] { r.map { A.sourceName($0, among: r) } }
        XCTAssertEqual(names([mc, docs]), ["DCIM", "Documents"], "unchanged without Blackmagic")
        XCTAssertEqual(names([mc, bm]), ["MotionCam", "Blackmagic"])
        XCTAssertEqual(names([mc, docs, bm]), ["MotionCam DCIM", "MotionCam Documents", "Blackmagic"])

        let rows = ["\(mc)/261205_101512_VIDEO_23mm.mcraw", "\(bm)/\(clipName)"].map {
            A.RemoteEntry(name: ($0 as NSString).lastPathComponent, path: $0, isDirectory: false, size: 1, mtime: 1)
        }
        func shown(_ hidden: Set<String>) -> [String] {
            PhoneGallery.arrange(rows, stock: [], includeStock: false, hidden: hidden).map(\.path)
        }
        XCTAssertEqual(shown([]).count, 2)
        XCTAssertEqual(shown([mc]), [rows[1].path])
        XCTAssertEqual(shown([bm]), [rows[0].path])
        XCTAssertEqual(shown([mc, bm]), [])
    }
}
