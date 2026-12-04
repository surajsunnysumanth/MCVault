import XCTest
@testable import MCRAWCore

final class MCRAWCoreTests: XCTestCase {
    /// Real-clip samples, only when they are present: point MCVAULT_SAMPLES at a colon-separated list to
    /// run the container tests against footage. The defaults are deliberately generic — a published
    /// repository must not name the author's home folder or their footage.
    static let samples: [String] = {
        let fromEnv = ProcessInfo.processInfo.environment["MCVAULT_SAMPLES"]?
            .split(separator: ":").map(String.init) ?? []
        return fromEnv.isEmpty
            ? ["/Volumes/Clips/260913_183109_VIDEO_23mm.mcraw",
               "/Volumes/Clips/260919_140926_VIDEO_26mm.mcraw"]
            : fromEnv
    }()

    func testParseRealContainer() throws {
        let url = URL(fileURLWithPath: Self.samples[0])
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "sample clip not present")

        let c = try MCRAWContainer.parse(url: url)
        XCTAssertEqual(c.containerVersion, 3)
        XCTAssertGreaterThan(c.frameCount, 100)
        XCTAssertEqual(c.offsets, c.offsets.sorted { $0.timestampNs < $1.timestampNs })

        let fps = try XCTUnwrap(c.medianFrameRate)
        XCTAssertGreaterThan(fps, 20)
        XCTAssertLessThan(fps, 30)

        let d = try XCTUnwrap(c.durationSeconds)
        XCTAssertGreaterThan(d, 1)

        // A frame count that matches the index table means the whole file was accounted for.
        XCTAssertEqual(c.frameCount, c.offsets.count)
        XCTAssertTrue(c.fileSize > 1_000_000_000)
    }

    func testFrameMetadata() throws {
        let url = URL(fileURLWithPath: Self.samples[0])
        try XCTSkipUnless(FileManager.default.fileExists(atPath: url.path), "sample clip not present")

        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as! NSNumber
        let c = try MCRAWContainer.parse(handle: fh, size: size.int64Value)

        let m = try XCTUnwrap(c.frameMetadata(at: 0, handle: fh))
        XCTAssertGreaterThan(m.width, 1000)
        XCTAssertGreaterThan(m.height, 1000)
        XCTAssertGreaterThan(m.iso, 0)
        XCTAssertEqual(m.asShotNeutral.count, 3)
    }

    func testZeroFrameContainerIsValid() throws {
        // A recording aborted at start: header + metadata + an index claiming zero frames.
        var data = Data("MOTION ".utf8)
        data.append(3)                                  // container version
        let meta = Data("{}".utf8)
        data.append(contentsOf: withUnsafeBytes(of: UInt32(3).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(meta.count).littleEndian) { Array($0) })
        data.append(meta)
        let indexOffset = UInt64(data.count) + 8 + 16
        data.append(contentsOf: withUnsafeBytes(of: UInt32(0).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: UInt32(16).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: Int32(bitPattern: 0x8A905612).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: Int32(0).littleEndian) { Array($0) })
        data.append(contentsOf: withUnsafeBytes(of: Int64(indexOffset).littleEndian) { Array($0) })

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aborted-\(UUID()).mcraw")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let c = try MCRAWContainer.parse(url: url)
        XCTAssertEqual(c.frameCount, 0)
        XCTAssertNil(c.durationSeconds)
        XCTAssertEqual(c.containerVersion, 3)
    }

    func testRejectsNonContainer() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("not-mcraw.mcraw")
        try Data(repeating: 0xAB, count: 4096).write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        XCTAssertThrowsError(try MCRAWContainer.parse(url: tmp))
    }

    func testFilenameTimestamp() {
        var c = DateComponents()
        c.year = 2026; c.month = 9; c.day = 13; c.hour = 18; c.minute = 31; c.second = 9
        let expected = Calendar(identifier: .gregorian).date(from: c)
        let got = FilenameTimestamp.parse("260913_183109_VIDEO_23mm.mcraw")
        XCTAssertEqual(got, expected)

        XCTAssertNil(FilenameTimestamp.parse("random.mcraw"))
        XCTAssertNil(FilenameTimestamp.parse("999999_999999_video.mcraw"))
    }

    func testDuplicateDetection() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        for (i, name) in ["a.mcraw", "b.mcraw", "c.mcraw"].enumerated() {
            // Same recording at three paths, plus one unrelated clip.
            let fp = i < 2 ? "fp-same" : (i == 2 ? "fp-other" : "fp-other")
            let clip = Clip(path: "/x/\(name)", fingerprint: fp, volume: "V", fileSize: 100, mtime: 0,
                            shotAt: nil, containerVersion: 3, numFrames: 1, durationS: nil, fps: nil,
                            width: 0, height: 0, iso: nil, lensMM: nil, aperture: nil, exposureNs: nil,
                            focusDistance: nil, isBinned: nil, cfa: nil, orientation: nil,
                            deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
                            hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false,
                            hasAccel: false, gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil,
                            present: true, indexedAt: 0)
            try cat.upsert(.init(clip: clip, frames: []))
        }
        let groups = try cat.duplicates()
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].paths.count, 2)
        XCTAssertEqual(groups[0].bytes, 200)
        try? FileManager.default.removeItem(at: dir)
    }

    func testCatalogRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        var clip = Clip(path: "/x/y.mcraw", volume: "V", fileSize: 10, mtime: 0, shotAt: 1_700_000_000,
                        containerVersion: 3, numFrames: 2, durationS: 1, fps: 24, width: 100, height: 50,
                        iso: 800, lensMM: 69, aperture: 1.7, exposureNs: 1000, focusDistance: 0.3,
                        isBinned: true, cfa: "gbrg", orientation: 90, deviceModel: "sm-s938b",
                        cameraId: "0/5", appVersion: "5.0.9", captureMode: "RAW_VIDEO",
                        hasAudio: true, audioRate: 48000, audioChannels: 2, hasGyro: false,
                        hasAccel: false, gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: 1,
                        present: true, indexedAt: 0)
        try cat.upsert(.init(clip: clip, frames: [.init(index: 0, timestampNs: 1, offset: 2)]))
        clip.iso = 1600
        clip.kind = .mlv
        clip.sampleX = 3
        clip.sampleY = 1
        clip.frameBytes = 8_200_000
        try cat.upsert(.init(clip: clip, frames: [.init(index: 0, timestampNs: 1, offset: 2)]))
        let rows = try cat.find(where: "iso = 1600")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].kind, .mlv, "the media kind must round-trip, not fall back to mcraw")
        XCTAssertEqual(rows[0].sampleX, 3, "RAWC sampling is what the inspector's Resolve row reads")
        XCTAssertEqual(rows[0].sampleY, 1)
        XCTAssertEqual(rows[0].frameBytes, 8_200_000)
        XCTAssertEqual(cat.summary().clips, 1, "upsert must not duplicate by path")
        try? FileManager.default.removeItem(at: dir)
    }

    /// An MLV carries no capture date in its name or container. The catalogue fills `shot_at` from the
    /// file date on open, so a row indexed before the fallback still joins the date sorts and calendar.
    func testMlvShotDateBackfillsFromFileDate() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("t.db")
        let cat = try Catalog(url: url)
        let stamp: TimeInterval = 1_796_324_454
        let clip = Clip(path: "/x/M04-0029.MLV", volume: "V", fileSize: 10, mtime: stamp, shotAt: nil,
                        containerVersion: 0, numFrames: 1, durationS: nil, fps: 23.976, width: 100,
                        height: 50, iso: nil, lensMM: nil, aperture: nil, exposureNs: nil,
                        focusDistance: nil, isBinned: nil, cfa: nil, orientation: nil, deviceModel: nil,
                        cameraId: nil, appVersion: nil, captureMode: nil, hasAudio: false, audioRate: nil,
                        audioChannels: nil, hasGyro: false, hasAccel: false, gpsLat: nil, gpsLon: nil,
                        gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
        var mlv = clip
        mlv.kind = .mlv
        let id = try cat.upsert(.init(clip: mlv, frames: []))

        let reopened = try Catalog(url: url)   // migrate() runs the idempotent backfill
        XCTAssertEqual(try reopened.clip(id: id)?.shotAt, stamp)
        try? FileManager.default.removeItem(at: dir)
    }
}
