import XCTest
@testable import MCRAWCore

/// The iPhone reader against `scripts/fakeidevice`, which behaves like libimobiledevice did on a real iPhone XS:
/// exit code 0 on a refusal, and a phone that can leave the bus in the middle of a file.
final class IPhoneTests: XCTestCase {
    private typealias A = AndroidOffload
    private let serial = "iphone-00000000-FAKEIPHONE"
    private var dir: URL!, phone: URL!, dest: URL!
    private let raw = "261219_121230_VIDEO_26mm.mcraw"
    private let log = "260905_154803_VIDEO_26mm_LogC3_ARRI-WG3.mov"
    private let bmd = "A001_12191214_C004.mov"

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("iphone-\(UUID().uuidString)")
        phone = dir.appendingPathComponent("phone"); dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        setenv("MCVAULT_IDEVICE_DIR", repo.appendingPathComponent("scripts/fakeidevice").path, 1)
        setenv("FAKE_IPHONE_ROOT", phone.path, 1)
        let motionCam = "com.motioncam.MotionCam-Pro-iOS/Documents/Recordings", media = "com.blackmagic-design.DaVinciCamera/Documents/Media"
        try put("\(motionCam)/\(raw)", 5000); try put("\(motionCam)/\(log)", 3000)
        try put("\(motionCam)/261219_121230_VIDEO_26mm.gcsv", 10)
        try put("\(media)/\(bmd)", 2000); try put("\(media)/Proxy/\(bmd)", 100)
        IPhone.stallLimit = 1; IPhone.returnLimit = 5
    }

    override func tearDown() {
        for k in ["MCVAULT_IDEVICE_DIR", "FAKE_IPHONE_ROOT", "FAKE_IPHONE_LOCKED"] { unsetenv(k) }
        IPhone.stallLimit = 20; IPhone.returnLimit = 15
        try? FileManager.default.removeItem(at: dir)
    }

    private func put(_ path: String, _ size: Int) throws {
        let url = phone.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((0 ..< size).map { UInt8($0 % 251) }).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_797_662_000)], ofItemAtPath: url.path)
    }

    private func arm(_ how: String, _ bytes: Int) throws { try Data("\(bytes)".utf8).write(to: phone.appendingPathComponent(how)) }

    /// Every file on the phone, to show nothing there changed.
    private func phoneFiles() -> [String] {
        (FileManager.default.enumerator(atPath: phone.path)?.allObjects as? [String] ?? []).filter { $0.contains(".m") }.sorted()
    }

    private func copy(_ files: [A.RemoteFile], mode: A.Mode = .copy, verify: Bool = false) -> A.Report {
        A.transfer(files, sourceRoots: IPhone.roots, to: dest, serial: serial, mode: mode, verifyHash: verify)
    }

    func testPathsStayInsideTheTwoAppFolders() {
        XCTAssertEqual(IPhone.resolve("/iPhone/MotionCam/a b.mcraw")?.remote, "/Documents/Recordings/a b.mcraw")
        XCTAssertEqual(IPhone.resolve("/iPhone/Blackmagic Camera")?.remote, "/Documents/Media")
        for bad in ["/iPhone", "/iPhone/MotionCam/../x", "/iPhone/MotionCamera/x", "/sdcard/DCIM/MotionCam"] {
            XCTAssertNil(IPhone.resolve(bad), bad)
        }
    }

    /// Lines as a real iPhone XS gave them.
    func testListingLines() {
        let out = """
        -rw-r--r--    1 mobile mobile 5045722884 19 Sep 2026 14:09:59 260919_140926_VIDEO_26mm.mcraw
        drwxr-xr-x    3 mobile mobile        224 19 Dec 2026 12:14:29 My Shoot
        Error: something
        """
        let e = IPhone.parseListing(out, in: "/iPhone/MotionCam", zone: TimeZone(identifier: "Asia/Kolkata")!)
        XCTAssertEqual(e.map(\.path), ["/iPhone/MotionCam/260919_140926_VIDEO_26mm.mcraw", "/iPhone/MotionCam/My Shoot"])
        XCTAssertEqual(e.map(\.isDirectory), [false, true])
        XCTAssertEqual(e.first?.size, 5_045_722_884)
        XCTAssertEqual(e.first?.date, ISO8601DateFormatter().date(from: "2026-09-19T14:09:59+05:30"))
    }

    func testDevices() throws {
        let found = IPhone.devices()
        XCTAssertEqual(found.map(\.serial), [serial])
        XCTAssertEqual(found.first?.model, "iPhone XS")
        XCTAssertEqual(found.map(\.isUsable), [true])
        XCTAssertEqual(try A.storage(serial: serial), .init(total: 64_000_000_000, free: 21_000_000_000))
        setenv("FAKE_IPHONE_LOCKED", "1", 1)
        XCTAssertEqual(IPhone.devices().map(\.isUsable), [false], "listed with its reason, not missing")
    }

    func testBothAppsAreListedWithoutProxies() throws {
        XCTAssertEqual(A.discoverSources(serial: serial), IPhone.roots)
        let files = A.list(roots: IPhone.roots, serial: serial)
        XCTAssertEqual(Set(files.files.map(\.name)), [raw, log, bmd])
        XCTAssertEqual(files.files.count, 3, "the proxy copy is not listed")
        XCTAssertTrue(files.failures.isEmpty)
        XCTAssertFalse(try A.listFolder(IPhone.roots[1], serial: serial).contains { $0.name == "Proxy" })
        XCTAssertEqual(IPhone.roots.map { A.sourceName($0, among: IPhone.roots) }, ["MotionCam", "Blackmagic"])
        XCTAssertEqual(A.sourceName(IPhone.roots[0]), "MotionCam")
        XCTAssertThrowsError(try A.listFolder("/iPhone/MotionCam/Nope", serial: serial))
    }

    func testAnAppThatIsNotInstalledIsLeftOut() throws {
        try FileManager.default.removeItem(at: phone.appendingPathComponent("com.blackmagic-design.DaVinciCamera"))
        XCTAssertEqual(A.discoverSources(serial: serial), [IPhone.roots[0]])
    }

    func testCopyFilesByDayAndSkipsWhatIsThere() throws {
        let files = A.list(roots: IPhone.roots, serial: serial).files
        // MD5 on: the phone cannot hash, so size decides rather than every file failing.
        let first = copy(files, verify: true)
        XCTAssertEqual([first.copied, first.failed, first.deleted], [3, 0, 0], "\(first.messages)")
        for path in ["20261219/\(raw)", "20260905/\(log)", "20261219/\(bmd)"] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent(path).path), path)
        }
        let original = phone.appendingPathComponent("com.motioncam.MotionCam-Pro-iOS/Documents/Recordings/\(raw)")
        XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent("20261219/\(raw)")), try Data(contentsOf: original))
        XCTAssertEqual(copy(files).skipped, 3)
    }

    func testOffloadReadsTwiceThenDeletesAndWritesAReceipt() throws {
        let files = A.list(roots: IPhone.roots, serial: serial).files
        let receipts = dir.appendingPathComponent("receipts")
        let writer = ReceiptWriter(.init(serial: serial, model: nil, source: "/iPhone", destination: dest.path, mode: .offload, hashVerified: true),
                                   directory: receipts)
        // Asked not to verify, it still does.
        let report = A.transfer(files, sourceRoots: IPhone.roots, to: dest, serial: serial, mode: .offload, verifyHash: false, receipt: writer)
        XCTAssertEqual([report.copied, report.failed, report.deleted], [3, 0, 3], "\(report.messages)")
        XCTAssertEqual(A.localSize(dest.appendingPathComponent("20261219/\(raw)")), 5000)
        XCTAssertEqual(phoneFiles().filter { !$0.contains("Proxy") && !$0.hasSuffix(".gcsv") && ($0 as NSString).pathExtension.hasPrefix("m") }, [], "only what was chosen goes")
        XCTAssertTrue(phoneFiles().contains { $0.contains("Proxy") })
        let receipt = try XCTUnwrap(ReceiptStore.load(from: receipts).first?.receipt)
        XCTAssertEqual(receipt.deleted, 3)
        XCTAssertTrue(receipt.clips.allSatisfy { $0.md5?.count == 32 })
        XCTAssertFalse(try FileManager.default.subpathsOfDirectory(atPath: dest.path).contains { $0.contains(".mcvault-") })
        XCTAssertThrowsError(try A.shell("rm -f '/iPhone/MotionCam/\(raw)'", serial: serial), "no adb command may name an iPhone")
    }

    func testOffloadKeepsWhatItCouldNotVerifyOrDelete() throws {
        let before = phoneFiles(), files = A.list(roots: IPhone.roots, serial: serial).files
        try arm("flaky", 1)
        let garbled = copy(files, mode: .offload)
        XCTAssertEqual([garbled.copied, garbled.failed, garbled.deleted], [0, 3, 0])
        XCTAssertEqual(phoneFiles(), before)
        try FileManager.default.removeItem(at: phone.appendingPathComponent("flaky"))
        // A different file of the same size on disk is a conflict: neither copy is touched.
        let there = dest.appendingPathComponent("20261219/\(raw)")
        try FileManager.default.createDirectory(at: there.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: 5000).write(to: there)
        XCTAssertEqual(copy([try file(raw)], mode: .offload).failed, 1)
        XCTAssertEqual(try Data(contentsOf: there), Data(count: 5000))
        try arm("norm", 1)
        let refused = copy([try file(log)], mode: .offload)
        XCTAssertEqual([refused.copied, refused.deleted], [1, 0])
        XCTAssertEqual(phoneFiles(), before)
    }

    func testOffloadNeedsRoomToReadTheLargestTwice() {
        let files = A.list(roots: IPhone.roots, serial: serial).files
        setenv("MCVAULT_FREE_BYTES", "14000", 1); defer { unsetenv("MCVAULT_FREE_BYTES") }     // 10000 in all, the largest 5000
        func check(_ mode: A.Mode) throws {
            try PhoneGallery.checkSpace(.init(motionCam: files, stock: []), source: "", sourceRoots: IPhone.roots, destination: dest, mode: mode, serial: serial)
        }
        XCTAssertNoThrow(try check(.copy)); XCTAssertThrowsError(try check(.offload))
    }

    private func file(_ name: String) throws -> A.RemoteFile {
        try XCTUnwrap(A.list(roots: IPhone.roots, serial: serial).files.first { $0.name == name })
    }

    func testDeleteTakesOnlyWhatWasAskedFor() throws {
        let chosen = [try file(log), try file(bmd)]
        XCTAssertEqual(A.deleteFromPhone(chosen, serial: serial), [.deleted, .deleted])
        XCTAssertEqual(A.list(roots: IPhone.roots, serial: serial).files.map(\.name), [raw])
        XCTAssertEqual(try String(contentsOf: phone.appendingPathComponent("removed"), encoding: .utf8),
                       "/Documents/Recordings/\(log)\n/Documents/Media/\(bmd)\n")
        XCTAssertEqual(A.deleteFromPhone(chosen, serial: serial), [.gone, .gone])
    }

    func testDeleteLeavesAChangedFileAFolderAndAnythingOutside() throws {
        let before = phoneFiles()
        let f = try file(raw)
        for wrong in [A.RemoteFile(path: f.path, size: f.size + 1), .init(path: "/iPhone/MotionCam", size: 0),
                      .init(path: "/iPhone/MotionCam/../x.mcraw", size: 1), .init(path: "/sdcard/DCIM/x.mcraw", size: 1)] {
            let answer = A.deleteFromPhone([wrong], serial: serial)[0]
            XCTAssertFalse(answer.isOff, "\(wrong.path): \(answer)")
        }
        XCTAssertEqual(phoneFiles(), before)
    }

    func testARefusedDeleteIsNotReportedAsDone() throws {
        try arm("norm", 1)
        let f = try file(raw)
        XCTAssertFalse(A.deleteFromPhone([f], serial: serial)[0].isOff)
        try FileManager.default.removeItem(at: phone.appendingPathComponent("norm"))
        try arm("unplugged", 1)
        XCTAssertFalse(A.deleteFromPhone([f], serial: serial)[0].isOff, "a phone that is not there has deleted nothing")
    }

    func testWiFiIsUsedOnlyWithoutTheCable() throws {
        try arm("wifi", 1)
        XCTAssertEqual(IPhone.devices().map(\.wireless), [false], "one phone, on the cable")
        try arm("unplugged", 1)
        let found = IPhone.devices()
        XCTAssertEqual(found.map(\.serial), [serial], "the same phone, the same serial")
        XCTAssertEqual(found.map(\.wireless), [true])
        let report = copy(A.list(roots: IPhone.roots, serial: serial).files)
        XCTAssertEqual(report.copied, 3, "\(report.messages)")
        XCTAssertEqual(A.deleteFromPhone([try file(bmd)], serial: serial), [.deleted])
        setenv("FAKE_IPHONE_LOCKED", "1", 1)
        XCTAssertEqual(IPhone.devices().map(\.state), [IPhone.asleep])
    }

    /// The cable is pulled out half-way and stays out: the file is finished over Wi-Fi.
    func testACopyGoesOnOverWiFiWhenTheCableIsPulled() throws {
        IPhone.returnLimit = 1
        try arm("wifi", 1); try arm("drop", 1700)
        let f = try file(raw)
        let report = A.transfer([f], sourceRoots: IPhone.roots, to: dest, serial: serial, mode: .copy, verifyHash: false,
                                fileStarted: { [phone] _, _ in
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) {
                while !FileManager.default.fileExists(atPath: phone!.appendingPathComponent("gone").path) { usleep(5_000) }
                try? Data("1".utf8).write(to: phone!.appendingPathComponent("unplugged"))
            }
        })
        XCTAssertEqual(report.copied, 1, "\(report.messages)")
        XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent("20261219/\(raw)")).count, 5000)
    }

    /// The cable blinks part-way: the phone comes back by itself and the file starts again from the beginning.
    func testADroppedCopyIsRetriedOnceAndComesOutWhole() throws {
        for how in ["drop", "hang"] {
            let file = try XCTUnwrap(A.list(roots: IPhone.roots, serial: serial).files.first { $0.name == raw })
            try arm(how, 1700)
            let report = copy([file])
            XCTAssertEqual(report.copied, 1, "\(how): \(report.messages)")
            let landed = dest.appendingPathComponent("20261219/\(raw)")
            XCTAssertEqual(try Data(contentsOf: landed).count, 5000, how)
            try FileManager.default.removeItem(at: landed)
        }
    }

    /// The phone does not come back: every file fails, quickly, and no partial copy is left.
    func testAPhoneThatStaysAwayLeavesNoPartialFile() throws {
        IPhone.returnLimit = 0
        let files = A.list(roots: IPhone.roots, serial: serial).files
        try arm("drop", 1000)
        let started = Date()
        let report = A.transfer(files, sourceRoots: IPhone.roots, to: dest, serial: serial, mode: .copy, verifyHash: false,
                                fileStarted: { [phone] i, _ in
            if i > 0 { try? Data("99".utf8).write(to: phone!.appendingPathComponent("gone")) }
        })
        XCTAssertEqual(report.failed, 3, "\(report.messages)")
        XCTAssertLessThan(Date().timeIntervalSince(started), 8)
        let left = (FileManager.default.enumerator(atPath: dest.path)?.allObjects as? [String] ?? []).filter { $0.contains(".m") }
        XCTAssertEqual(left, [])
        XCTAssertTrue(report.messages.contains { $0.contains("iPhone is disconnected") }, "\(report.messages)")
    }
}
