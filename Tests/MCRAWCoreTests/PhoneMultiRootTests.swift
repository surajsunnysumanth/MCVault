import XCTest
@testable import MCRAWCore

/// A phone with MotionCam recordings in two places at once — DirectLog movies in `DCIM/MotionCam`, MCRAW
/// containers in `Documents/MotionCam` — the state the owner's phone is really in. Discovery, listing and a
/// Copy batch are driven end to end through `scripts/fakeadb/adb`, which re-parses `adb shell` lines with sh
/// the way a handset does; nothing here touches a real phone.
final class PhoneMultiRootTests: XCTestCase {
    typealias A = AndroidOffload
    private let dcim = "/sdcard/DCIM/MotionCam"
    private let docs = "/sdcard/Documents/MotionCam"

    private var sandbox: URL!
    private var phone: URL { sandbox.appendingPathComponent("phone") }

    override func setUpWithError() throws {
        sandbox = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-roots-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: sandbox, withIntermediateDirectories: true)
        let adb = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/fakeadb/adb")
        guard FileManager.default.isExecutableFile(atPath: adb.path) else {
            throw XCTSkip("scripts/fakeadb/adb not found at \(adb.path)")
        }
        setenv("MCVAULT_ADB", adb.path, 1)
        setenv("FAKE_ADB_ROOT", phone.path, 1)
    }

    override func tearDown() {
        unsetenv("MCVAULT_ADB")
        unsetenv("FAKE_ADB_ROOT")
        try? FileManager.default.removeItem(at: sandbox)
    }

    /// A file on the fake phone at a phone path (`/sdcard/…`), `bytes` long.
    @discardableResult
    private func put(_ remote: String, bytes: Int, fill: UInt8 = 7) throws -> A.RemoteFile {
        let local = phone.appendingPathComponent(String(remote.dropFirst()))
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: fill, count: bytes).write(to: local)
        return A.RemoteFile(path: remote, size: Int64(bytes), mtime: nil)
    }

    private let mov1 = "261205_101512_VIDEO_23mm_LogC3_ARRI-WG3.mov"
    private let mov2 = "261205_103044_VIDEO_70mm_LogC3_ARRI-WG3.mov"
    private let raw1 = "261205_102010_VIDEO_23mm.mcraw"
    private let raw2 = "261204_180501_VIDEO_117mm.mcraw"

    /// DCIM: two DirectLog movies, a still, and a Trip folder with one movie. Documents: two MCRAW clips,
    /// and a Trip folder of its own with an undated clip — the two Trip folders must stay apart.
    private func stageBothRoots() throws {
        try put("\(dcim)/\(mov1)", bytes: 300, fill: 1)
        try put("\(dcim)/\(mov2)", bytes: 310, fill: 2)
        try put("\(dcim)/261205_101900.dng", bytes: 50)                    // a still: not a recording
        try put("\(dcim)/Trip/261203_090000_VIDEO_23mm_LogC3_ARRI-WG3.mov", bytes: 120, fill: 3)
        try put("\(docs)/\(raw1)", bytes: 400, fill: 4)
        try put("\(docs)/\(raw2)", bytes: 410, fill: 5)
        try put("\(docs)/Trip/take 2.mcraw", bytes: 90, fill: 6)
        try put("\(docs)/notes.txt", bytes: 10)
    }

    // MARK: discovery

    func testDiscoveryFindsEveryNonEmptyRootInPriorityOrder() throws {
        try stageBothRoots()
        try FileManager.default.createDirectory(at: phone.appendingPathComponent("sdcard/MotionCam"),
                                                withIntermediateDirectories: true)   // exists, empty
        XCTAssertEqual(A.discoverSources(), [dcim, docs], "the empty /sdcard/MotionCam is not a source")
        XCTAssertEqual(A.discoverSource(), dcim, "the single-root call still answers with the first")
    }

    func testDiscoveryWithOnlyTheLegacyRoot() throws {
        try put("\(docs)/\(raw1)", bytes: 10)
        XCTAssertEqual(A.discoverSources(), [docs])
    }

    func testNestedCandidateIsListedOnce() throws {
        try put("\(docs)/\(raw1)", bytes: 10)
        XCTAssertEqual(A.discoverSources(candidates: ["/sdcard/Documents", docs]), ["/sdcard/Documents"],
                       "a root inside another would list its files twice")
    }

    // MARK: listing

    func testCombinedRecursiveListingHasEveryRecordingOnce() throws {
        try stageBothRoots()
        let listing = A.list(roots: [dcim, docs])
        XCTAssertTrue(listing.failures.isEmpty, "\(listing.failures)")
        let names = Set(listing.files.map(\.name))
        XCTAssertEqual(names, [mov1, mov2, "261203_090000_VIDEO_23mm_LogC3_ARRI-WG3.mov", raw1, raw2, "take 2.mcraw"])
        XCTAssertEqual(listing.files.count, 6, "no duplicates")
        XCTAssertEqual(listing.files.filter { A.sourceRoot(for: $0.path, in: [dcim, docs]) == dcim }.count, 3)
        XCTAssertEqual(listing.files.filter { A.sourceRoot(for: $0.path, in: [dcim, docs]) == docs }.count, 3)
        // Asking for the same root twice cannot double anything either.
        XCTAssertEqual(A.list(roots: [dcim, docs, dcim]).files.count, 6)
    }

    func testARootThatDisappearsDoesNotEmptyTheOther() throws {
        try stageBothRoots()
        try FileManager.default.removeItem(at: phone.appendingPathComponent("sdcard/DCIM"))
        let listing = A.list(roots: [dcim, docs])
        XCTAssertEqual(Set(listing.files.map(\.name)), [raw1, raw2, "take 2.mcraw"])

        let top = A.listFolders([dcim, docs], serial: nil)
        XCTAssertNotNil(top.failures[dcim], "the missing folder is reported")
        XCTAssertEqual(Set(top.entries.filter(\.isClip).map(\.name)), [raw1, raw2], "and the other still listed")
    }

    func testCombinedTopLevelKeepsBothTripFoldersApart() throws {
        try stageBothRoots()
        let top = A.listFolders([dcim, docs], serial: nil)
        XCTAssertTrue(top.failures.isEmpty)
        let trips = top.entries.filter { $0.isDirectory && $0.name == "Trip" }.map(\.path).sorted()
        XCTAssertEqual(trips, ["\(dcim)/Trip", "\(docs)/Trip"])
        XCTAssertEqual(Set(top.entries.filter(\.isClip).map(\.name)), [mov1, mov2, raw1, raw2],
                       "the still and the text file are not clips")
        XCTAssertEqual(Set(top.entries.map(\.path)).count, top.entries.count)
    }

    func testNewSinceCountsClipsInEitherRoot() throws {
        try stageBothRoots()
        let files = A.list(roots: [dcim, docs]).files
        // A receipt from an earlier batch that took raw2 only; everything here is dated after it.
        let receipt = OffloadReceipt(createdAt: Date(timeIntervalSince1970: 0), serial: "FAKESERIAL", model: nil,
                                     source: docs, destination: "/tmp/x", mode: .copy, hashVerified: false,
                                     clips: [A.FileResult(remotePath: "\(docs)/\(raw2)", localPath: nil, size: 410,
                                                          outcome: .copied)])
        let n = try XCTUnwrap(A.newSince(files, receipt: receipt))
        // "New since" counts MCRAW only (as before); raw2 is known; raw1 and take 2 are new.
        XCTAssertEqual(n.paths, ["\(docs)/\(raw1)", "\(docs)/Trip/take 2.mcraw"])
    }

    // MARK: a batch that spans both roots

    func testCopyBatchSpanningBothRootsFilesByDayAndRecordsEachRoot() throws {
        try stageBothRoots()
        let roots = [dcim, docs]
        let files = A.list(roots: roots).files.sorted { $0.path < $1.path }
        let dest = sandbox.appendingPathComponent("vault")
        let receiptsDir = sandbox.appendingPathComponent("receipts")
        let source = A.batchSource(files, roots: roots, fallback: dcim)
        XCTAssertEqual(source, "/sdcard", "a batch from two roots is sourced at the folder above them")
        let used = A.roots(of: files, in: roots)
        XCTAssertEqual(used, roots)
        let writer = ReceiptWriter(OffloadReceipt(serial: "FAKESERIAL", model: "SM S938B", source: source,
                                                  sources: used, destination: dest.path, mode: .copy,
                                                  hashVerified: true), directory: receiptsDir)

        XCTAssertNoThrow(try A.checkSpace(files, source: source, sourceRoots: roots, destination: dest, mode: .copy))
        let report = A.transfer(files, source: source, sourceRoots: roots, to: dest, serial: "FAKESERIAL",
                                mode: .copy, verifyHash: true, receipt: writer)
        XCTAssertEqual(report.failed, 0, report.messages.joined(separator: "\n"))
        XCTAssertEqual(report.copied, 6)

        let fm = FileManager.default
        func has(_ rel: String) -> Bool { fm.fileExists(atPath: dest.appendingPathComponent(rel).path) }
        XCTAssertTrue(has("20261205/\(mov1)"), "DCIM movies filed by day")
        XCTAssertTrue(has("20261205/\(mov2)"))
        XCTAssertTrue(has("20261205/\(raw1)"), "Documents clips filed by the same rule, into the same day")
        XCTAssertTrue(has("20261204/\(raw2)"))
        XCTAssertTrue(has("20261203/261203_090000_VIDEO_23mm_LogC3_ARRI-WG3.mov"), "a subfolder clip with a date")
        XCTAssertTrue(has("Trip/take 2.mcraw"), "undated: its path under its own root, not under /sdcard")
        XCTAssertFalse(has("Documents"), "the root's own folders are never recreated")
        XCTAssertFalse(has("DCIM"))
        XCTAssertTrue(fm.fileExists(atPath: phone.appendingPathComponent("sdcard/DCIM/MotionCam/\(mov1)").path),
                      "Copy leaves the phone untouched")

        // The receipt says which root every file came from.
        let saved = try OffloadReceipt.decode(Data(contentsOf: try XCTUnwrap(report.receiptURL)))
        XCTAssertEqual(saved.source, "/sdcard")
        XCTAssertEqual(saved.sources, roots)
        XCTAssertEqual(saved.clips.count, 6)
        for clip in saved.clips {
            let expected = clip.remotePath.hasPrefix(dcim + "/") ? dcim : docs
            XCTAssertEqual(clip.sourceRoot, expected, clip.remotePath)
        }
        XCTAssertTrue(saved.clips.allSatisfy { $0.md5?.count == 32 }, "md5 verified on both sides")
    }

    func testSameNameInBothRootsNeverLandsOnOneFile() throws {
        // Two undated recordings with one name, one in each root: they would both file as `same.mcraw`.
        let a = try put("\(dcim)/same.mcraw", bytes: 64, fill: 1)
        let b = try put("\(docs)/same.mcraw", bytes: 64, fill: 2)
        let dest = sandbox.appendingPathComponent("vault")
        let report = A.transfer([a, b], source: "/sdcard", sourceRoots: [dcim, docs], to: dest,
                                serial: "FAKESERIAL", mode: .offload, verifyHash: true)
        XCTAssertEqual(report.copied, 1)
        XCTAssertEqual(report.failed, 1)
        XCTAssertEqual(report.deleted, 1)
        let second = try XCTUnwrap(report.results.last)
        XCTAssertEqual(second.outcome, .failed)
        XCTAssertFalse(second.phoneDeleted, "the second file is left on the phone")
        XCTAssertEqual(second.sourceRoot, docs)
        XCTAssertTrue(second.note?.contains("same name") == true, second.note ?? "")
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.appendingPathComponent("sdcard/Documents/MotionCam/same.mcraw").path))
        XCTAssertEqual(try Data(contentsOf: dest.appendingPathComponent("same.mcraw")), Data(repeating: 1, count: 64),
                       "the first file's bytes, untouched by the second")
    }

    func testSingleSourceCallsKeepTheirOldLayout() throws {
        // No sourceRoots: exactly the old rule, a prefix strip of `source`.
        try put("\(docs)/Trip/take 2.mcraw", bytes: 20)
        let f = A.RemoteFile(path: "\(docs)/Trip/take 2.mcraw", size: 20)
        let dest = sandbox.appendingPathComponent("vault")
        let report = A.transfer([f], source: "/sdcard/Documents", to: dest, mode: .copy, verifyHash: false)
        XCTAssertEqual(report.copied, 1, report.messages.joined(separator: "\n"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("MotionCam/Trip/take 2.mcraw").path))
        XCTAssertEqual(report.results.first?.sourceRoot, "/sdcard/Documents")
    }

    // MARK: pure rules

    func testRootRules() {
        XCTAssertTrue(A.isUnder("\(dcim)/a.mov", root: dcim))
        XCTAssertTrue(A.isUnder(dcim, root: dcim + "/"))
        XCTAssertFalse(A.isUnder("/sdcard/DCIM/MotionCamera/a.mov", root: dcim), "a prefix is not a parent")
        XCTAssertEqual(A.sourceRoot(for: "\(docs)/Trip/x.mcraw", in: [dcim, docs]), docs)
        XCTAssertNil(A.sourceRoot(for: "/sdcard/Movies/x.mov", in: [dcim, docs]))
        XCTAssertEqual(A.relativePath("\(docs)/Trip/x.mcraw", roots: [dcim, docs], fallback: dcim), "Trip/x.mcraw")
        XCTAssertEqual(A.relativePath("/sdcard/Other/x.mcraw", roots: [dcim, docs], fallback: "/sdcard"), "Other/x.mcraw")
        XCTAssertEqual(A.sourceLabel(dcim), "DCIM")
        XCTAssertEqual(A.sourceLabel(docs), "DOCUMENTS")
        XCTAssertEqual(A.sourceName(docs), "Documents")
        XCTAssertEqual(A.sourceName("/sdcard/MotionCam"), "MotionCam")
        XCTAssertEqual(A.sourceName("/storage/emulated/0/DCIM/MotionCam"), "DCIM")
        XCTAssertEqual(A.commonParent([dcim, docs]), "/sdcard")
        XCTAssertEqual(A.commonParent([dcim]), dcim)
        let one = [A.RemoteFile(path: "\(docs)/a.mcraw", size: 1)]
        XCTAssertEqual(A.batchSource(one, roots: [dcim, docs], fallback: dcim), docs, "one root: that root")
        XCTAssertEqual(A.roots(of: one, in: [dcim, docs]), [docs])
    }

    func testOldReceiptsWithoutRootsStillDecode() throws {
        let json = """
        {"version":1,"createdAt":"2026-11-21T09:45:00Z","serial":"R5","source":"/sdcard/Documents/MotionCam",
         "destination":"/Volumes/V","mode":"offload","hashVerified":true,"stopped":false,
         "clips":[{"remotePath":"/sdcard/Documents/MotionCam/a.mcraw","size":5,"outcome":"copied","phoneDeleted":true}]}
        """
        let r = try OffloadReceipt.decode(Data(json.utf8))
        XCTAssertNil(r.sources)
        XCTAssertNil(r.clips.first?.sourceRoot)
        XCTAssertEqual(r.deleted, 1)
    }
}
