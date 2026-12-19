import XCTest
@testable import MCRAWCore

final class PhoneMarksTests: XCTestCase {
    private let a = "/sdcard/DCIM/a|b.mcraw", b = "/iPhone/Camera Roll/100APPLE/IMG_0001.HEIC"

    func testAMarkBelongsToOneFileOnOnePhone() {
        var m = PhoneMarks()
        m.set(1, a, size: 10, serial: "one"); m.set(-1, b, size: 20, serial: "two")
        XCTAssertEqual([m.flag(a, size: 10, serial: "one"), m.flag(b, size: 20, serial: "two")], [1, -1])
        XCTAssertEqual([m.flag(a, size: 11, serial: "one"), m.flag(a, size: 10, serial: "two")], [0, 0])
        m.set(-1, a, size: 10, serial: "one")
        XCTAssertEqual(m.flag(a, size: 10, serial: "one"), -1)
        m.set(0, a, size: 10, serial: "one"); m.set(0, b, size: 20, serial: "two")
        XCTAssertTrue(m.isEmpty)
    }

    func testCopiedClipsTakeTheirMarksOnce() {
        var m = PhoneMarks()
        m.set(1, a, size: 10, serial: "one"); m.set(-1, b, size: 20, serial: "one")
        let first = m.handOver { $0 == "a|b.mcraw|10" ? 7 : nil }
        XCTAssertEqual(first.map(\.id), [7]); XCTAssertEqual(first.map(\.flag), [1])
        XCTAssertEqual(m.flag(a, size: 10, serial: "one"), 0)
        XCTAssertEqual(m.flag(b, size: 20, serial: "one"), -1, "not copied yet: it waits")
        XCTAssertTrue(m.handOver { $0 == "a|b.mcraw|10" ? 7 : nil }.isEmpty)
    }

    func testSurvivesARestartAndABrokenFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("marks-\(UUID().uuidString)/phone-marks.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        XCTAssertTrue(PhoneMarks.load(from: url).isEmpty)
        var m = PhoneMarks(); m.set(1, a, size: 10, serial: "one")
        try m.save(to: url)
        XCTAssertEqual(PhoneMarks.load(from: url), m)
        try Data("nonsense".utf8).write(to: url)
        XCTAssertTrue(PhoneMarks.load(from: url).isEmpty)
    }
}
