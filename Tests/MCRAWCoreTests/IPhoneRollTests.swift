import XCTest
@testable import MCRAWCore

/// An iPhone's camera roll against `FolderRoll`, the stand-in. `CameraRoll` itself needs a real phone.
final class IPhoneRollTests: XCTestCase {
    private typealias A = AndroidOffload
    private let serial = "iphone-00000000-FAKEIPHONE", folder = "/iPhone/Camera Roll/100APPLE"
    private var dir: URL!, phone: URL!, dest: URL!
    private let shot = Date(timeIntervalSince1970: 1_797_662_000)

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("roll-\(UUID().uuidString)")
        phone = dir.appendingPathComponent("phone"); dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        setenv("MCVAULT_IDEVICE_DIR", repo.appendingPathComponent("scripts/fakeidevice").path, 1)
        setenv("FAKE_IPHONE_ROOT", phone.path, 1)
        for (name, size) in [("IMG_0001.HEIC", 500), ("IMG_0001.MOV", 300), ("IMG_0002.MOV", 900), ("IMG_0003.PNG", 50), ("IMG_0004.DNG", 700)] {
            try put("Camera Roll/100APPLE/" + name, size)
        }
        try put("com.motioncam.MotionCam-Pro-iOS/Documents/Recordings/261219_121230_VIDEO_26mm.mcraw", 40)
    }

    override func tearDown() {
        for k in ["MCVAULT_IDEVICE_DIR", "FAKE_IPHONE_ROOT"] { unsetenv(k) }
        try? FileManager.default.removeItem(at: dir)
    }

    private func put(_ path: String, _ size: Int) throws {
        let url = phone.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0 ..< size).map { UInt8($0 % 251) }).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: shot], ofItemAtPath: url.path)
    }

    private func steer(_ name: String) throws { try Data().write(to: phone.appendingPathComponent(name)) }
    private func onPhone() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: phone.appendingPathComponent("Camera Roll/100APPLE").path).sorted() }
    private func list() throws -> StockCamera.Listing { try StockCamera.list(serial: serial) }

    func testListsPhotosAndVideosAndCountsWhatItLeavesOut() throws {
        let l = try list()
        XCTAssertEqual(l.items.map(\.displayName), ["IMG_0001.HEIC", "IMG_0002.MOV", "IMG_0004.DNG"])
        XCTAssertEqual(l.items.map(\.kind), [.still, .video, .still])
        XCTAssertEqual(l.items[0].remotePath, "\(folder)/IMG_0001.HEIC")
        XCTAssertEqual(l.items[0].captureDate, shot)
        XCTAssertEqual(StockCamera.ownerLabel(l.items[0].ownerPackage), "iPhone Camera")
        XCTAssertFalse(l.items[0].ownerConfident)
        XCTAssertEqual(l.excluded, [.screenshot: 1, .livePhotoMovie: 1])
        XCTAssertFalse(l.someInCloud)
        try steer("cloud")
        XCTAssertTrue(try list().someInCloud)
    }

    /// Numbers start over in another folder: those are other pictures, and a video there is its own.
    func testSameNameInAnotherFolderIsAnotherItem() {
        func p(_ folder: String, _ name: String) -> IPhoneRoll.Photo { .init(folder: folder, name: name, size: 1, type: "") }
        let l = IPhoneRoll.assemble([p("100APPLE", "IMG_0001.HEIC"), p("110APPLE", "IMG_0001.MOV"), p("110APPLE", "IMG_0001.aae")])
        XCTAssertEqual(l.items.map(\.remotePath), ["\(folder)/IMG_0001.HEIC", "/iPhone/Camera Roll/110APPLE/IMG_0001.MOV"])
        XCTAssertEqual(l.excluded, [.notMedia: 1])
    }

    func testSaysWhyTheRollCannotBeRead() throws {
        try steer("locked")
        XCTAssertThrowsError(try list()) { XCTAssertEqual($0 as? IPhoneRoll.Failure, .locked) }
        try steer("wifi-only")
        XCTAssertThrowsError(try list()) { XCTAssertEqual($0 as? IPhoneRoll.Failure, .needsCable) }
    }

    func testCopiesIntoTheDayAndLeavesThePhoneAlone() throws {
        let items = try list().items, before = try onPhone()
        let report = StockCamera.copy(items, to: dest, serial: serial)
        XCTAssertEqual([report.copied, report.failed], [3, 0])
        let day = DateFolderOrganiser.folderName(forTimestamp: shot.timeIntervalSince1970)!
        let local = dest.appendingPathComponent("\(day)/IMG_0002.MOV")
        XCTAssertEqual(A.localSize(local), 900)
        XCTAssertTrue(StockCamera.isStockPath(local.path))
        XCTAssertEqual(try onPhone(), before)
        XCTAssertEqual(StockCamera.copy(items, to: dest, serial: serial).skipped, 3)
    }

    func testAHalfFileIsNeverKept() throws {
        let items = try list().items
        try steer("short")
        XCTAssertEqual(StockCamera.copy(items, to: dest, serial: serial).failed, 3)
        let left = FileManager.default.enumerator(at: dest, includingPropertiesForKeys: [.isRegularFileKey])!
            .compactMap { $0 as? URL }.filter { !$0.hasDirectoryPath }
        XCTAssertEqual(left, [])
    }

    /// Read twice, compared, deleted. A Live Photo is copied but stays: its motion part is not copied.
    func testOffloadDeletesWhatItVerifiedAndKeepsALivePhoto() throws {
        let report = StockCamera.copy(try list().items, to: dest, serial: serial, mode: .offload)
        XCTAssertEqual([report.copied, report.deleted, report.failed], [3, 2, 0], "\(report.results.compactMap(\.note))")
        XCTAssertEqual(try onPhone(), ["IMG_0001.HEIC", "IMG_0001.MOV", "IMG_0003.PNG"])
        XCTAssertTrue(report.results[0].note?.contains("Live Photo") == true)
        for r in report.results { XCTAssertEqual(r.md5, A.md5(URL(fileURLWithPath: try XCTUnwrap(r.localPath)))) }
        let left = try FileManager.default.subpathsOfDirectory(atPath: dest.path).filter { $0.contains("mcvault-part") || $0.contains("mcvault-check") }
        XCTAssertEqual(left, [])
    }

    func testOffloadKeepsAnEditedPhoto() throws {
        for (name, other) in [("IMG_0010.HEIC", "IMG_E0010.JPG"), ("IMG_0011.HEIC", "IMG_0011.AAE"), ("IMG_0012.HEIC", "IMG_O0012.AAE")] {
            try put("Camera Roll/100APPLE/" + name, 600); try put("Camera Roll/100APPLE/" + other, 20)
            let item = try XCTUnwrap(list().items.first { $0.displayName == name })
            let report = StockCamera.copy([item], to: dest, serial: serial, mode: .offload)
            XCTAssertEqual([report.copied, report.deleted], [1, 0], name)
            XCTAssertTrue(try onPhone().contains(name))
        }
    }

    func testOffloadDeletesNothingItCouldNotVerify() throws {
        let items = try list().items, before = try onPhone()
        for how in ["flaky", "short"] {
            try steer(how)
            let report = StockCamera.copy(items, to: dest, serial: serial, mode: .offload)
            XCTAssertEqual([report.copied, report.failed, report.deleted], [0, 3, 0], how)
            try FileManager.default.removeItem(at: phone.appendingPathComponent(how))
        }
        try steer("norm")          // verified, but the phone will not delete (iCloud Photos)
        let report = StockCamera.copy(items, to: dest, serial: serial, mode: .offload)
        XCTAssertEqual([report.copied, report.failed, report.deleted], [3, 0, 0])
        XCTAssertEqual(try onPhone(), before)
    }

    func testDeletesOnlyWhatWasNamedBesideRecordings() throws {
        let recording = A.RemoteFile(path: "/iPhone/MotionCam/261219_121230_VIDEO_26mm.mcraw", size: 40)
        let files: [A.RemoteFile] = [.init(path: "\(folder)/IMG_0002.MOV", size: 900), recording,
                                     .init(path: "\(folder)/IMG_0004.DNG", size: 701), .init(path: "\(folder)/IMG_0009.HEIC", size: 1)]
        let out = A.deleteFromPhone(files, serial: serial)
        XCTAssertEqual([out[0], out[1], out[3]], [.deleted, .deleted, .gone])
        XCTAssertFalse(out[2].isOff)
        XCTAssertEqual(try onPhone(), ["IMG_0001.HEIC", "IMG_0001.MOV", "IMG_0003.PNG", "IMG_0004.DNG"])
        try steer("norm")
        XCTAssertFalse(A.deleteFromPhone([.init(path: "\(folder)/IMG_0004.DNG", size: 700)], serial: serial)[0].isOff)
    }

    func testPathsStayInsideTheRoll() {
        XCTAssertTrue(IPhoneRoll.holds("\(folder)/a.HEIC"))
        for bad in [IPhoneRoll.root, "\(folder)/../../x", "/iPhone/MotionCam/a.mcraw", "/iPhone/Camera Rolls/a"] { XCTAssertFalse(IPhoneRoll.holds(bad), bad) }
    }
}
