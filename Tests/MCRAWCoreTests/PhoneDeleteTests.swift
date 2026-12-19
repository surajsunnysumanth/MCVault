import XCTest
@testable import MCRAWCore

/// Delete from Phone on Android, through `scripts/fakeadb/adb`: its `rm` refuses anything outside the stand-in.
final class PhoneDeleteTests: XCTestCase {
    private typealias A = AndroidOffload
    private var phone: URL!
    private let dir = "/sdcard/DCIM/MotionCam"

    override func setUpWithError() throws {
        phone = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-del-\(UUID().uuidString)")
        let adb = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("scripts/fakeadb/adb")
        setenv("MCVAULT_ADB", adb.path, 1); setenv("FAKE_ADB_ROOT", phone.path, 1)
    }

    override func tearDown() {
        unsetenv("MCVAULT_ADB"); unsetenv("FAKE_ADB_ROOT")
        try? FileManager.default.removeItem(at: phone)
    }

    private func put(_ path: String, _ size: Int) throws -> A.RemoteFile {
        let url = phone.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(count: size).write(to: url)
        return .init(path: path, size: Int64(size))
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: phone.appendingPathComponent(path).path) }

    func testDeletesTheNamedFilesAndNothingElse() throws {
        let a = try put("\(dir)/a.mcraw", 10), odd = try put("\(dir)/it's $(one) *.mcraw", 20)
        let keep = try put("\(dir)/it's one x.mcraw", 20), stock = try put("/sdcard/DCIM/Camera/20261219_1.mp4", 5)
        XCTAssertEqual(A.deleteFromPhone([a, odd, stock], serial: "FAKESERIAL"), [.deleted, .deleted, .deleted])
        XCTAssertEqual([a, odd, stock, keep].map { exists($0.path) }, [false, false, false, true])
        XCTAssertEqual(A.deleteFromPhone([a], serial: "FAKESERIAL"), [.gone])
    }

    func testLeavesAChangedFileAFolderAndAWrongPhone() throws {
        let a = try put("\(dir)/a.mcraw", 10)
        for (wrong, serial) in [(A.RemoteFile(path: a.path, size: 11), "FAKESERIAL"), (.init(path: dir, size: 0), "FAKESERIAL"),
                                (.init(path: "\(dir)/../MotionCam/a.mcraw", size: 10), "FAKESERIAL"), (a, "OTHERPHONE")] {
            XCTAssertFalse(A.deleteFromPhone([wrong], serial: serial)[0].isOff, "\(wrong.path) on \(serial)")
        }
        XCTAssertTrue(exists(a.path))
    }
}
