import XCTest
@testable import MCRAWCore

/// The numbers the transfer peek reads: a measured, smoothed speed, and the byte counts every library batch
/// (copy, move, undo, import) now reports with its progress.
final class TransferProgressTests: XCTestCase {

    // MARK: the meter

    func testSteadyRateWithJitterReadsCloseToTheTrueRate() throws {
        var m = TransferMeter(startedAt: 0)
        let rate = 40_000_000.0
        var bytes: Int64 = 0
        // Bursty ticks every 0.5 s, ±30% around 40 MB/s: a single tick would read anywhere from 28 to 52.
        let jitter: [Double] = [1.3, 0.7, 1.2, 0.8, 1.25, 0.75, 1.1, 0.9, 1.3, 0.7, 1.2, 0.8, 1.0, 1.0, 1.15, 0.85]
        for (i, j) in jitter.enumerated() {
            bytes += Int64(rate * 0.5 * j)
            m.record(bytes: bytes, at: Double(i + 1) * 0.5)
        }
        let r = try XCTUnwrap(m.bytesPerSecond)
        XCTAssertEqual(r, rate, accuracy: rate * 0.06, "smoothed over the window, not the last tick")
        XCTAssertEqual(m.bytes, bytes)
    }

    func testNoRateUntilTheWindowSpansEnoughTime() {
        var m = TransferMeter(startedAt: 100)
        m.record(bytes: 10_000_000, at: 100.2)
        m.record(bytes: 20_000_000, at: 100.5)
        XCTAssertNil(m.bytesPerSecond, "half a second is not enough to call a speed")
        XCTAssertNil(m.eta(remaining: 1_000_000_000))
        m.record(bytes: 30_000_000, at: 101.0)
        XCTAssertNotNil(m.bytesPerSecond)
    }

    func testCountsNeverRunBackwardsAcrossAFileBoundary() throws {
        var m = TransferMeter(startedAt: 0)
        m.record(bytes: 50_000_000, at: 1)
        m.record(bytes: 10_000_000, at: 2)      // a file landed, the part counter reset before the tally caught up
        XCTAssertEqual(m.bytes, 50_000_000)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(m.bytesPerSecond), 0)
    }

    func testOldSamplesLeaveTheWindowSoASlowdownShows() throws {
        var m = TransferMeter(startedAt: 0, window: 3, smoothing: 1)
        var bytes: Int64 = 0
        for i in 1 ... 20 { bytes += 50_000_000; m.record(bytes: bytes, at: Double(i) * 0.5) }   // 100 MB/s
        for i in 21 ... 40 { bytes += 5_000_000; m.record(bytes: bytes, at: Double(i) * 0.5) }   // 10 MB/s
        XCTAssertEqual(try XCTUnwrap(m.bytesPerSecond), 10_000_000, accuracy: 1_000_000)
        XCTAssertLessThanOrEqual(m.samples.count, 8, "only the window and its anchor are kept")
    }

    func testEtaElapsedAndAverage() throws {
        var m = TransferMeter(startedAt: 1000)
        for i in 1 ... 10 { m.record(bytes: Int64(i) * 20_000_000, at: 1000 + Double(i)) }   // 20 MB/s
        XCTAssertEqual(try XCTUnwrap(m.eta(remaining: 200_000_000)), 10, accuracy: 0.5)
        XCTAssertEqual(m.elapsed(at: 1010), 10)
        XCTAssertEqual(try XCTUnwrap(m.average(at: 1010)), 20_000_000, accuracy: 1)
        XCTAssertNil(TransferMeter(startedAt: 0).average(at: 0.1))
    }

    func testTextForms() {
        XCTAssertEqual(TransferText.rate(38_200_000), "38.2 MB/s")
        XCTAssertEqual(TransferText.rate(nil), "—")
        XCTAssertEqual(TransferText.rate(0), "—")
        XCTAssertEqual(TransferText.duration(42), "0:42")
        XCTAssertEqual(TransferText.duration(725), "12:05")
        XCTAssertEqual(TransferText.duration(3729), "1:02:09")
        XCTAssertEqual(TransferText.duration(nil), "—")
        XCTAssertEqual(TransferText.percent(41, of: 100), "41%")
        XCTAssertEqual(TransferText.percent(9_999, of: 10_000), "99%", "never 100% before the last byte")
        XCTAssertEqual(TransferText.percent(10_000, of: 10_000), "100%")
        XCTAssertEqual(TransferText.percent(1, of: 0), "—")
    }

    // MARK: library batches report bytes

    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-xfer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func clip(_ path: String, id: Int64 = 0) -> Clip {
        Clip(id: id, path: path, fingerprint: "", volume: "V", fileSize: 1, mtime: 0, shotAt: nil,
             containerVersion: 1, numFrames: 1, durationS: nil, fps: nil, width: 0, height: 0, iso: nil,
             lensMM: nil, aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil,
             orientation: nil, deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
             hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false,
             gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
    }

    private func file(_ name: String, bytes: Int, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try Data(repeating: UInt8(bytes % 251), count: bytes).write(to: url)
        return url
    }

    private func env(_ sameVolume: @escaping VolumeTest) -> ClipMover.Environment {
        var e = ClipMover.Environment()
        e.sameVolume = sameVolume
        e.mountedStems = { [] }
        e.isDataless = { _ in false }
        e.journalURL = dir.appendingPathComponent("moves.json")
        e.index = { [unowned self] url in .init(clip: self.clip(url.path), frames: []) }
        return e
    }

    /// Collects every tick a batch posts.
    private final class Ticks: @unchecked Sendable {
        var all: [ClipMover.Progress] = []
    }

    private func assertSane(_ ticks: [ClipMover.Progress], total: Int64, file: StaticString = #filePath,
                            line: UInt = #line) {
        XCTAssertFalse(ticks.isEmpty, file: file, line: line)
        XCTAssertTrue(ticks.allSatisfy { $0.totalBytes == total }, "every tick carries the batch total", file: file, line: line)
        let shown = ticks.map(\.batchBytes)
        XCTAssertEqual(shown, shown.sorted(), "the batch's bytes only grow", file: file, line: line)
        XCTAssertEqual(ticks.last?.doneBytes, total, file: file, line: line)
        XCTAssertEqual(ticks.last?.batchFraction ?? 0, 1, accuracy: 1e-9, file: file, line: line)
        XCTAssertTrue(ticks.allSatisfy { $0.fileBytes <= $0.fileTotal }, file: file, line: line)
    }

    func testCopyReportsFileAndBatchBytes() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("c.db"))
        let src = dir.appendingPathComponent("src")
        let a = try file("a.mcraw", bytes: 9 << 20, in: src)      // larger than one 8 MiB chunk
        let b = try file("b.mcraw", bytes: 3_000, in: src)
        let ids = try [a, b].map { try cat.upsert(.init(clip: clip($0.path), frames: [])) }
        let dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let ticks = Ticks()
        let report = ClipMover.copy(clipIds: ids, to: dest, catalog: cat, organiseByDate: false,
                                    env: env { _, _ in false }) { ticks.all.append($0) }
        let total = Int64((9 << 20) + 3_000)
        XCTAssertEqual(report.moved.count, 2, report.lines.joined(separator: "\n"))
        assertSane(ticks.all, total: total)
        // Mid-file ticks for the big one: it streams in chunks, and says how far through itself it is.
        XCTAssertTrue(ticks.all.contains { $0.name == "a.mcraw" && $0.fileBytes > 0 && $0.fileBytes < $0.fileTotal })
        XCTAssertEqual(ticks.all.last?.copiedBytes, total, "a copy streams every byte")
        XCTAssertEqual(report.totalBytes, total)
        XCTAssertEqual(report.doneBytes, total)
        XCTAssertEqual(report.copiedBytes, total)
    }

    func testSameVolumeMoveIsARenameAndStreamsNothing() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("m.db"))
        let a = try file("a.mcraw", bytes: 4_096, in: dir.appendingPathComponent("here"))
        let id = try cat.upsert(.init(clip: clip(a.path), frames: []))
        let dest = dir.appendingPathComponent("there")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let ticks = Ticks()
        let report = ClipMover.move(clipIds: [id], to: dest, catalog: cat, env: env { _, _ in true }) { ticks.all.append($0) }
        XCTAssertEqual(report.moved.count, 1, report.lines.joined(separator: "\n"))
        assertSane(ticks.all, total: 4_096)
        XCTAssertEqual(report.copiedBytes, 0, "a rename copies nothing, so no speed can be read off it")
        XCTAssertEqual(report.doneBytes, 4_096)
    }

    func testCrossVolumeMoveAndItsUndoBothStreamTheBytes() throws {
        let volA = dir.appendingPathComponent("volA"), volB = dir.appendingPathComponent("volB")
        let cat = try Catalog(url: dir.appendingPathComponent("x.db"))
        let a = try file("a.mcraw", bytes: 70_000, in: volA)
        let id = try cat.upsert(.init(clip: clip(a.path), frames: []))
        try FileManager.default.createDirectory(at: volB, withIntermediateDirectories: true)
        let e = env(Volumes.simulated(roots: [volA, volB]))

        let there = Ticks()
        let moved = ClipMover.move(clipIds: [id], to: volB, catalog: cat, env: e) { there.all.append($0) }
        XCTAssertEqual(moved.copiedBytes, 70_000, moved.lines.joined(separator: "\n"))
        assertSane(there.all, total: 70_000)

        let back = Ticks()
        let undone = ClipMover.undoLast(catalog: cat, env: e) { back.all.append($0) }
        XCTAssertEqual(undone.moved.count, 1, undone.lines.joined(separator: "\n"))
        assertSane(back.all, total: 70_000)
        XCTAssertEqual(undone.copiedBytes, 70_000)
    }

    func testSkippedClipsAreOutsideTheBatchBytes() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("s.db"))
        let src = dir.appendingPathComponent("src")
        let a = try file("a.mcraw", bytes: 1_000, in: src)
        let b = try file("b.mcraw", bytes: 5_000, in: src)
        let ids = try [a, b].map { try cat.upsert(.init(clip: clip($0.path), frames: [])) }
        let dest = dir.appendingPathComponent("dest")
        _ = try file("b.mcraw", bytes: 5_000, in: dest)          // already there: a skip

        let ticks = Ticks()
        let report = ClipMover.copy(clipIds: ids, to: dest, catalog: cat, organiseByDate: false,
                                    env: env { _, _ in false }) { ticks.all.append($0) }
        XCTAssertEqual(report.moved.count, 1)
        XCTAssertEqual(report.skipped.count, 1)
        assertSane(ticks.all, total: 1_000)
    }

    func testImportReportsBytesEvenWhenIndexingFails() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("i.db"))
        let a = try file("261205_101512_VIDEO_23mm.mcraw", bytes: 2_048, in: dir.appendingPathComponent("finder"))
        let dest = dir.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let ticks = Ticks()
        // Not a real container, so the index step fails — but the copy itself landed and was counted.
        let report = ClipMover.importFiles([a], into: dest, catalog: cat, env: env { _, _ in false }) { ticks.all.append($0) }
        XCTAssertEqual(report.outcomes.count, 1)
        assertSane(ticks.all, total: 2_048)
        XCTAssertEqual(report.copiedBytes, 2_048)
    }
}
