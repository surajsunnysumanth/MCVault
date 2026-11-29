import XCTest
@testable import MCRAWCore

/// Receipts, "new since", free space, the Copy/Offload decision table, and the phone-browser parsers.
/// Everything that touches adb end to end is in scripts/phone-browser-selftest.sh.
final class PhoneOffloadTests: XCTestCase {
    typealias A = AndroidOffload

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mcv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func receipt(serial: String = "R5CT30", model: String? = "SM S938B", at date: Date,
                         mode: A.Mode = .offload, clips: [A.FileResult] = []) -> OffloadReceipt {
        OffloadReceipt(createdAt: date, serial: serial, model: model, source: A.defaultSource,
                       destination: "/Volumes/VAULT/Phone", mode: mode, hashVerified: mode == .offload, clips: clips)
    }

    private func clip(_ name: String, _ size: Int64, outcome: A.FileResult.Outcome = .copied,
                      deleted: Bool = false) -> A.FileResult {
        A.FileResult(remotePath: "\(A.defaultSource)/\(name)", localPath: "/Volumes/VAULT/Phone/\(name)", size: size,
                     mtime: 1_763_700_000, md5: outcome == .failed ? nil : String(repeating: "a", count: 32),
                     outcome: outcome, phoneDeleted: deleted, note: outcome == .failed ? "md5 mismatch" : nil)
    }

    // MARK: receipts

    func testReceiptRoundTripsThroughJSON() throws {
        let r = receipt(at: Date(timeIntervalSince1970: 1_763_726_400.5), clips: [
            clip("261121_134830_VIDEO_63mm.mcraw", 1_234_567_890, deleted: true),
            clip("Sub Folder/take 2 ☕.mcraw", 42, outcome: .skipped),
            clip("bad.mcraw", 7, outcome: .failed),
        ])
        let data = try r.encoded()
        let back = try OffloadReceipt.decode(data)
        // ISO 8601 in JSON keeps whole seconds; everything else must survive exactly.
        XCTAssertEqual(back.createdAt.timeIntervalSince1970, 1_763_726_400, accuracy: 1)
        var normalised = back; normalised.createdAt = r.createdAt
        XCTAssertEqual(normalised, r)

        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        for key in ["\"serial\"", "\"model\"", "\"source\"", "\"mode\" : \"offload\"", "\"remotePath\"",
                    "\"localPath\"", "\"size\"", "\"md5\"", "\"phoneDeleted\" : true"] {
            XCTAssertTrue(json.contains(key), "receipt JSON should carry \(key)")
        }
        XCTAssertEqual(back.copied, 1); XCTAssertEqual(back.skipped, 1); XCTAssertEqual(back.failed, 1)
        XCTAssertEqual(back.deleted, 1); XCTAssertEqual(back.bytes, 1_234_567_890)
    }

    func testReceiptFileNameIsISO8601AndSerialSafe() {
        let r = receipt(serial: "192.168.1.44:5555", at: Date(timeIntervalSince1970: 1_763_726_400))
        XCTAssertEqual(r.fileName, "20251121T120000Z-192.168.1.44_5555.json")
    }

    func testStoreWritesLoadsNewestFirstAndSkipsJunk() throws {
        let dir = try tempDir()
        let old = receipt(at: Date(timeIntervalSince1970: 1_700_000_000), mode: .copy)
        let new = receipt(at: Date(timeIntervalSince1970: 1_760_000_000))
        try ReceiptStore.write(old, to: dir)
        let url = try ReceiptStore.write(new, to: dir)
        try Data("{ not json".utf8).write(to: dir.appendingPathComponent("broken.json"))
        XCTAssertEqual(url.lastPathComponent, new.fileName)
        let loaded = ReceiptStore.load(from: dir)
        XCTAssertEqual(loaded.map(\.receipt.mode), [.offload, .copy], "newest first; the broken file is skipped")
    }

    func testWriterRewritesTheReceiptAfterEveryFile() throws {
        let dir = try tempDir()
        let w = ReceiptWriter(receipt(at: Date()), directory: dir)
        w.record(clip("a.mcraw", 1, deleted: true))
        // Simulate a crash here: the file on disk must already list the deletion.
        let mid = try OffloadReceipt.decode(Data(contentsOf: XCTUnwrap(w.url)))
        XCTAssertEqual(mid.clips.count, 1)
        XCTAssertTrue(mid.clips[0].phoneDeleted)
        XCTAssertNil(mid.finishedAt)
        w.record(clip("b.mcraw", 2, outcome: .failed))
        let url = w.finish(stopped: false)
        let done = try OffloadReceipt.decode(Data(contentsOf: XCTUnwrap(url)))
        XCTAssertEqual(done.clips.count, 2)
        XCTAssertNotNil(done.finishedAt)
        XCTAssertEqual(ReceiptStore.load(from: dir).count, 1, "one batch, one file, rewritten in place")
    }

    // MARK: new since last offload

    private let batchTime = Date(timeIntervalSince1970: 1_763_726_400)   // 21 Nov 2025 12:00 UTC
    private func phone(_ name: String, _ size: Int64, _ mtime: Int64?) -> A.RemoteFile {
        A.RemoteFile(path: "\(A.defaultSource)/\(name)", size: size, mtime: mtime)
    }

    func testNoReceiptMeansNoBadge() {
        XCTAssertNil(A.newSince([phone("a.mcraw", 1, 1)], receipt: nil))
    }

    func testNewSinceCountsOnlyUnrecordedClipsFromAfterTheBatch() throws {
        let r = receipt(at: batchTime, clips: [clip("kept.mcraw", 100), clip("failed.mcraw", 50, outcome: .failed)])
        let t = Int64(batchTime.timeIntervalSince1970)
        let files = [
            phone("kept.mcraw", 100, t + 9_000),       // in the receipt; mtime bumped later → still known
            phone("new1.mcraw", 10, t + 60),           // shot after → new
            phone("new2.mcraw", 20, t),                // same second as the batch started → new
            phone("left-out.mcraw", 30, t - 3_600),    // already there, not selected → not "new since"
            phone("undated.mcraw", 40, nil),           // no date → counted, never hidden
            phone("kept.mcraw.jpg", 5, t + 60),        // not a clip
        ]
        let n = try XCTUnwrap(A.newSince(files, receipt: r))
        XCTAssertEqual(n.count, 3)
        XCTAssertEqual(n.paths, Set(["new1.mcraw", "new2.mcraw", "undated.mcraw"].map { "\(A.defaultSource)/\($0)" }))
        XCTAssertEqual(n.since, batchTime)
    }

    func testNewSinceMatchesOnNameAndSizeNotNameAlone() throws {
        let r = receipt(at: batchTime, clips: [clip("VID_1.mcraw", 100)])
        let t = Int64(batchTime.timeIntervalSince1970)
        // Same name, different size, recorded after the batch: a different recording.
        let n = try XCTUnwrap(A.newSince([phone("VID_1.mcraw", 999, t + 10)], receipt: r))
        XCTAssertEqual(n.count, 1)
        // A clip moved into a subfolder on the phone is the same recording.
        let moved = A.RemoteFile(path: "\(A.defaultSource)/Trip/VID_1.mcraw", size: 100, mtime: t + 10)
        XCTAssertEqual(A.newSince([moved], receipt: r)?.count, 0)
    }

    func testFailedEntriesAreNotKnown() throws {
        let r = receipt(at: batchTime, clips: [clip("bad.mcraw", 7, outcome: .failed)])
        let t = Int64(batchTime.timeIntervalSince1970)
        XCTAssertEqual(A.newSince([phone("bad.mcraw", 7, t + 5)], receipt: r)?.count, 1)
    }

    func testNewestReceiptIsChosenBySerialEvenAfterTheDeviceIsRenamed() {
        let older = receipt(serial: "R5CT30", model: "SM S938B", at: Date(timeIntervalSince1970: 1_700_000_000))
        let renamed = receipt(serial: "R5CT30", model: "Suraj's S25 Ultra", at: Date(timeIntervalSince1970: 1_760_000_000))
        let otherPhoneSameModel = receipt(serial: "ZZ9999", model: "SM S938B", at: Date(timeIntervalSince1970: 1_770_000_000))
        let all = [older, otherPhoneSameModel, renamed]
        XCTAssertEqual(ReceiptStore.newest(for: "R5CT30", in: all), renamed,
                       "a model-name change must not orphan the phone's history")
        XCTAssertEqual(ReceiptStore.newest(for: "ZZ9999", in: all), otherPhoneSameModel)
        XCTAssertNil(ReceiptStore.newest(for: "NEVERSEEN", in: all))
    }

    // MARK: free space

    func testShortfall() {
        XCTAssertNil(A.spaceShortfall(needed: 10, available: 10))
        XCTAssertNil(A.spaceShortfall(needed: 0, available: 0))
        XCTAssertEqual(A.spaceShortfall(needed: 18_400_000_000, available: 12_100_000_000), 6_300_000_000)
    }

    func testBytesNeededDiscountsCompleteLocalFiles() throws {
        let dest = try tempDir()
        try Data(count: 64).write(to: dest.appendingPathComponent("have.mcraw"))
        try Data(count: 10).write(to: dest.appendingPathComponent("partial.mcraw"))
        let files = [phone("have.mcraw", 64, 1), phone("partial.mcraw", 32, 1), phone("missing.mcraw", 100, 1)]
        XCTAssertEqual(A.bytesNeeded(files, destination: dest, mode: .copy), 132)
        // Offload re-pulls the present file into a .part beside it, one at a time.
        XCTAssertEqual(A.bytesNeeded(files, destination: dest, mode: .offload), 196)
    }

    func testCheckSpaceRefusesAndSaysHowMuchIsShort() throws {
        let dest = try tempDir().appendingPathComponent("not yet created")
        setenv("MCVAULT_FREE_BYTES", "1000", 1)
        defer { unsetenv("MCVAULT_FREE_BYTES") }
        XCTAssertNoThrow(try A.checkSpace([phone("a.mcraw", 1000, 1)], destination: dest, mode: .copy))
        XCTAssertThrowsError(try A.checkSpace([phone("a.mcraw", 600, 1), phone("b.mcraw", 900, 1)],
                                              destination: dest, mode: .offload)) { error in
            guard case A.Failure.insufficientSpace(let needed, let available, _) = error else {
                return XCTFail("wrong error \(error)")
            }
            XCTAssertEqual(needed, 1500); XCTAssertEqual(available, 1000)
            XCTAssertTrue("\(error)".contains("500 bytes short"), "\(error)")
        }
    }

    func testRealFreeSpaceIsReadForAFolderThatDoesNotExistYet() throws {
        let dest = try tempDir().appendingPathComponent("a/b/c")
        let free = try XCTUnwrap(A.availableBytes(at: dest))
        XCTAssertGreaterThan(free, 0)
    }

    // MARK: Copy / Offload decision table

    private let md5 = String(repeating: "0", count: 32)

    func testCopyNeverDeletes() {
        let cases: [A.Evidence] = [
            .init(expectedSize: 10, pull: .pulled(localSize: 10), hash: .matched(md5)),
            .init(expectedSize: 10, pull: .pulled(localSize: 10)),
            .init(expectedSize: 10, pull: .skippedExisting),
        ]
        for e in cases {
            for require in [false, true] {
                XCTAssertFalse(A.decide(mode: .copy, requireHash: require, e).deletePhoneCopy, "\(e)")
            }
        }
        XCTAssertEqual(A.decide(mode: .copy, requireHash: false, cases[1]).outcome, .copied)
        XCTAssertEqual(A.decide(mode: .copy, requireHash: false, cases[2]).outcome, .skipped)
    }

    func testOffloadDeletesOnlyAfterAVerifiedPull() {
        let ok = A.Evidence(expectedSize: 10, pull: .pulled(localSize: 10), hash: .matched(md5))
        let v = A.decide(mode: .offload, requireHash: true, ok)
        XCTAssertEqual(v.outcome, .copied)
        XCTAssertTrue(v.deletePhoneCopy)

        let keeps: [(String, A.Evidence)] = [
            ("skip", .init(expectedSize: 10, pull: .skippedExisting)),
            ("skip even with a matching hash", .init(expectedSize: 10, pull: .skippedExisting, hash: .matched(md5))),
            ("pull failed", .init(expectedSize: 10, pull: .failed("device offline"))),
            ("short copy", .init(expectedSize: 10, pull: .pulled(localSize: 9), hash: .matched(md5))),
            ("md5 mismatch", .init(expectedSize: 10, pull: .pulled(localSize: 10), hash: .mismatched(remote: md5, local: "1" + md5.dropFirst()))),
            ("md5 unavailable", .init(expectedSize: 10, pull: .pulled(localSize: 10), hash: .unavailable("no md5sum"))),
            ("md5 not checked", .init(expectedSize: 10, pull: .pulled(localSize: 10), hash: .notChecked)),
            ("name conflict", .init(expectedSize: 10, pull: .pulled(localSize: 10), hash: .matched(md5), conflict: true)),
            ("not stored", .init(expectedSize: 10, pull: .pulled(localSize: 10), hash: .matched(md5), stored: false)),
        ]
        for (label, e) in keeps {
            let v = A.decide(mode: .offload, requireHash: true, e)
            XCTAssertFalse(v.deletePhoneCopy, label)
            XCTAssertNotEqual(v.outcome, .copied, label)
            XCTAssertNotNil(v.note, "\(label) should explain itself")
        }
    }

    func testCLIOnlyNoHashOffloadStillNeedsAFullSizePull() {
        // --no-hash: size is the only check, but skips and short copies still never delete.
        XCTAssertTrue(A.decide(mode: .offload, requireHash: false,
                               .init(expectedSize: 10, pull: .pulled(localSize: 10))).deletePhoneCopy)
        XCTAssertFalse(A.decide(mode: .offload, requireHash: false,
                                .init(expectedSize: 10, pull: .pulled(localSize: 3))).deletePhoneCopy)
        XCTAssertFalse(A.decide(mode: .offload, requireHash: false,
                                .init(expectedSize: 10, pull: .skippedExisting)).deletePhoneCopy)
        XCTAssertFalse(A.decide(mode: .offload, requireHash: false,
                                .init(expectedSize: 10, pull: .pulled(localSize: 10),
                                      hash: .mismatched(remote: md5, local: "f" + md5.dropFirst()))).deletePhoneCopy)
    }

    /// Every combination: deletion implies every safety condition.
    func testDeletionImpliesEverySafetyCondition() {
        let pulls: [A.Evidence.Pull] = [.skippedExisting, .failed("x"), .pulled(localSize: 9), .pulled(localSize: 10)]
        let hashes: [A.HashCheck] = [.notChecked, .matched(md5), .mismatched(remote: md5, local: "x"), .unavailable("x")]
        var deletions = 0
        for mode in A.Mode.allCases {
            for require in [false, true] {
                for pull in pulls { for hash in hashes { for conflict in [false, true] { for stored in [false, true] {
                    let e = A.Evidence(expectedSize: 10, pull: pull, hash: hash, conflict: conflict, stored: stored)
                    guard A.decide(mode: mode, requireHash: require, e).deletePhoneCopy else { continue }
                    deletions += 1
                    XCTAssertEqual(mode, .offload)
                    XCTAssertEqual(pull, .pulled(localSize: 10))
                    XCTAssertFalse(conflict); XCTAssertTrue(stored)
                    if require { XCTAssertEqual(hash, .matched(md5)) }
                    if case .mismatched = hash { XCTFail("deleted on an md5 mismatch") }
                }}}}
            }
        }
        // offload+require: matched only (1); offload+!require: notChecked, matched, unavailable (3).
        XCTAssertEqual(deletions, 4)
    }

    // MARK: listing parsers

    func testParsesBatchedFolderStatWithSpacesUnicodeAndFolders() {
        let out = """
        41f9 3488 1763726400 Sub Folder
        81b0 1234567890 1763726401 261121_134830_VIDEO_63mm.mcraw
        81b0 42 1763726402 take 2 – Café ☕.mcraw
        81b0 9 1763726403 it's here.mcraw
        81b0 5 1763726404 notes.txt
        stat: cannot stat 'gone': No such file or directory

        """
        let entries = A.parseFolderStat(out, in: "/sdcard/Documents/MotionCam/")
        XCTAssertEqual(entries.count, 5, "the error line is dropped")
        XCTAssertTrue(entries[0].isDirectory)
        XCTAssertEqual(entries[0].path, "/sdcard/Documents/MotionCam/Sub Folder")
        XCTAssertEqual(entries[1].size, 1_234_567_890)
        XCTAssertEqual(entries[1].mtime, 1_763_726_401)
        XCTAssertEqual(entries[2].name, "take 2 – Café ☕.mcraw")
        XCTAssertTrue(entries[2].isClip)
        XCTAssertEqual(entries[3].name, "it's here.mcraw")
        XCTAssertFalse(entries[4].isClip)
    }

    func testParsesRecursiveStat() {
        let out = "64 1763726400 /sdcard/Documents/MotionCam/a.mcraw\n32 1763726401 /sdcard/Documents/MotionCam/Sub Folder/take 2.mcraw\n/sdcard/x.mcraw\n"
        let files = A.parseStat(out)
        XCTAssertEqual(files.count, 2, "a bare path (old toybox) does not parse as stat output")
        XCTAssertEqual(files[1].path, "/sdcard/Documents/MotionCam/Sub Folder/take 2.mcraw")
        XCTAssertEqual(files[1].mtime, 1_763_726_401)
    }

    func testParsesDF() {
        let plain = """
        Filesystem     1K-blocks     Used Available Use% Mounted on
        /dev/fuse      231011228 50000000 181011228  22% /storage/emulated

        """
        XCTAssertEqual(A.parseDF(plain), A.Storage(total: 231_011_228 * 1024, free: 181_011_228 * 1024))
        let wrapped = """
        Filesystem                         1K-blocks     Used Available Use% Mounted on
        /dev/block/by-name/a-very-long-userdata-name
                                           231011228 50000000 181011228  22% /data

        """
        XCTAssertEqual(A.parseDF(wrapped)?.free, 181_011_228 * 1024)
        XCTAssertNil(A.parseDF("df: /sdcard/: Permission denied\n"))
    }

    func testSidecarsMatchTheStemOnly() {
        func e(_ n: String) -> A.RemoteEntry { A.RemoteEntry(name: n, path: "/p/\(n)", isDirectory: false, size: 1, mtime: 1) }
        let clip = e("VID_1.mcraw")
        let all = [clip, e("VID_1.jpg"), e("VID_1_thumb.png"), e("VID_10.jpg"), e("VID_1.txt"), e("VID_1.thumbnail")]
        XCTAssertEqual(A.sidecars(for: clip, in: all).map(\.name), ["VID_1.thumbnail", "VID_1_thumb.png", "VID_1.jpg"])
        XCTAssertTrue(A.sidecars(for: clip, in: [clip]).isEmpty)
    }

    func testShellQuotingSurvivesQuotesAndSpaces() {
        XCTAssertEqual(A.shQuote("/sdcard/it's a clip.mcraw"), "'/sdcard/it'\\''s a clip.mcraw'")
        XCTAssertEqual(A.shQuote("plain"), "'plain'")
    }

    /// The thumbnail sits beside the preview copy, in the same `<serial>/<size>/<name>` shape, with the
    /// name kept exactly as the phone wrote it and `.jpg` appended.
    func testThumbCacheMirrorsThePreviewCache() {
        let remote = "/sdcard/DCIM/MotionCam/261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov"
        let thumb = A.thumbURL(remote: remote, size: 440_872_500, serial: "R5CY:1")
        XCTAssertEqual(thumb.lastPathComponent, "261129_172301_VIDEO_117mm_LogC3_ARRI-WG3.mov.jpg")
        XCTAssertEqual(thumb.deletingLastPathComponent().lastPathComponent, "440872500")
        XCTAssertEqual(thumb.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent, "R5CY-1")
        XCTAssertEqual(thumb.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().lastPathComponent, "thumb-cache")
        // A size that changed on the phone must not answer for the old file, and nothing renders a thumb
        // for a clip that was never previewed.
        XCTAssertNotEqual(thumb, A.thumbURL(remote: remote, size: 1, serial: "R5CY:1"))
        XCTAssertNil(A.cachedThumb(remote: "/sdcard/nowhere/never-previewed.mcraw", size: 7, serial: "NOPE"))
    }
}
