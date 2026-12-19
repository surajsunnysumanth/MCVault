import XCTest
@testable import MCRAWCore

final class ClipPlacesTests: XCTestCase {
    private func clip(_ id: Int64, _ volume: String, _ name: String, size: Int64 = 100, fp: String = "",
                      present: Bool = true) -> Clip {
        var c = Clip(path: "/Volumes/\(volume)/\(name)", volume: volume, fileSize: size, mtime: 0, shotAt: nil,
                     containerVersion: 3, numFrames: 10, durationS: 1, fps: 24, width: 10, height: 10,
                     iso: nil, lensMM: nil, aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil,
                     cfa: nil, orientation: nil, deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
                     hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false,
                     gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil, present: present, indexedAt: 0)
        c.id = id
        c.fingerprint = fp
        return c
    }

    func testFingerprintFindsARenamedCopyOnAnotherDrive() {
        let p = ClipPlaces(clips: [clip(1, "A", "x.mcraw", fp: "aa"), clip(2, "B", "renamed.mcraw", fp: "aa"),
                                   clip(3, "A", "y.mcraw", size: 40, fp: "bb")])
        XCTAssertEqual(p.others(1), ["B"])
        XCTAssertEqual(p.others(2), ["A"])
        XCTAssertEqual(p.others(3), [])
        XCTAssertEqual(p.usage("A"), .init(ownCount: 1, sharedCount: 1, ownBytes: 40, sharedBytes: 100, partners: ["B"]))
    }

    func testMoviesMatchOnNameAndSizeTogether() {
        let p = ClipPlaces(clips: [clip(1, "A", "m.mov"), clip(2, "B", "m.mov"), clip(3, "C", "m.mov", size: 101)])
        XCTAssertEqual(p.others(1), ["B"])
        XCTAssertEqual(p.others(3), [])
    }

    func testTwoCopiesOnOneDriveAreNotABackup() {
        let p = ClipPlaces(clips: [clip(1, "A", "x", fp: "aa"), clip(2, "A", "copy of x", fp: "aa")])
        XCTAssertEqual(p.others(1), [])
        XCTAssertEqual(p.usage("A").ownCount, 2)
    }

    func testAMissingFileIsNotACopy() {
        let p = ClipPlaces(clips: [clip(1, "A", "x", fp: "aa"), clip(2, "B", "x", fp: "aa", present: false)])
        XCTAssertEqual(p.others(1), [])
        XCTAssertEqual(p.usage("B"), .init())
    }

    func testLampsKeepSmallSharesVisibleAndNeverOverflow() {
        XCTAssertEqual(DriveSpace.lamps([0.5, 0.25, 0], columns: 40), [20, 10, 0])
        XCTAssertEqual(DriveSpace.lamps([0.0001, 0, 0.5], columns: 43), [2, 0, 22])
        XCTAssertEqual(DriveSpace.lamps([0.99, 0.01, 0.01], columns: 43).reduce(0, +), 43)
        XCTAssertEqual(DriveSpace.lamps([1, 1], columns: 0), [0, 0])
    }

    func testLowSpace() {
        XCTAssertTrue(DriveSpace(total: 1000, free: 99).isLow)
        XCTAssertFalse(DriveSpace(total: 1000, free: 100).isLow)
        XCTAssertNil(DriveSpace.read(volume: "No Such Drive \(UUID())"))
    }
}
