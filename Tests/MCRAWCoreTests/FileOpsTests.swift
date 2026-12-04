import XCTest
@testable import MCRAWCore

/// The file layer: the Trash and back, and a folder rename that keeps the catalogue's paths honest.
///
/// Nothing here touches the owner's real Trash: `FileOps.trash` takes the mover, and the tests pass one that
/// moves into a directory of their own.
final class FileOpsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-fileops-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ name: String, in folder: URL? = nil, bytes: Int = 8) throws -> URL {
        let url = (folder ?? root).appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: bytes).write(to: url)
        return url
    }

    /// A Trash that lives inside the test's own directory, so nothing real is written.
    private func fakeTrash(_ trash: URL) -> (URL) throws -> URL {
        { url in
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
    }

    // MARK: trash and restore

    func testTrashMovesEveryFileAndSaysWhereEachWent() throws {
        let a = try file("a.mcraw"), b = try file("b.mcraw")
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([a, b], using: fakeTrash(trash))
        XCTAssertEqual(moved.count, 2)
        XCTAssertTrue(moved.allSatisfy(\.ok), "\(moved)")
        XCTAssertFalse(FileManager.default.fileExists(atPath: a.path))
        XCTAssertEqual(moved.map { $0.destination?.lastPathComponent }, ["a.mcraw", "b.mcraw"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.appendingPathComponent("a.mcraw").path))
    }

    func testOneFailureDoesNotStopTheRest() throws {
        let a = try file("a.mcraw")
        let missing = root.appendingPathComponent("gone.mcraw")
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([missing, a], using: fakeTrash(trash))
        XCTAssertFalse(moved[0].ok)
        XCTAssertNotNil(moved[0].error)
        XCTAssertTrue(moved[1].ok, "the batch continues")
    }

    func testRestorePutsFilesBackWhereTheyWere() throws {
        let a = try file("a.mcraw", in: root.appendingPathComponent("day"))
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([a], using: fakeTrash(trash))
        XCTAssertTrue(moved[0].ok)

        let back = FileOps.restore(moved)
        XCTAssertTrue(back.allSatisfy(\.ok), "\(back)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trash.appendingPathComponent("a.mcraw").path))
    }

    func testRestoreRemakesTheFolderIfItWentToo() throws {
        let folder = root.appendingPathComponent("day")
        let a = try file("a.mcraw", in: folder)
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([a], using: fakeTrash(trash))
        try FileManager.default.removeItem(at: folder)

        XCTAssertTrue(FileOps.restore(moved).allSatisfy(\.ok))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    /// A file that reappeared at the old path is somebody else's now; the restore must not clobber it.
    func testRestoreNeverOverwrites() throws {
        let a = try file("a.mcraw")
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([a], using: fakeTrash(trash))
        _ = try file("a.mcraw", bytes: 99)

        let back = FileOps.restore(moved)
        XCTAssertFalse(back.allSatisfy(\.ok))
        let size = (try? FileManager.default.attributesOfItem(atPath: a.path))?[.size] as? NSNumber
        XCTAssertEqual(size?.intValue, 99, "the newer file is left alone")
    }

    func testPermanentDeleteRemovesOnlyExplicitFiles() throws {
        let take = try file("reject.mcraw", bytes: 128)
        let keep = try file("keep.mcraw")
        let results = FileOps.deletePermanently([take])
        XCTAssertEqual(results.count, 1)
        XCTAssertTrue(results[0].ok)
        XCTAssertEqual(results[0].bytes, 128)
        XCTAssertFalse(FileManager.default.fileExists(atPath: take.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testPermanentDeleteRefusesFoldersAndSymlinksAndContinuesAfterFailure() throws {
        let keep = try file("keep.mcraw")
        let folder = root.appendingPathComponent("folder")
        _ = try file("inside.mcraw", in: folder)
        let link = root.appendingPathComponent("link.mcraw")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: keep)
        let missing = root.appendingPathComponent("missing.mcraw")
        let reject = try file("reject.mcraw")
        let results = FileOps.deletePermanently([folder, link, missing, reject])
        XCTAssertEqual(results.map(\.ok), [false, false, false, true])
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("inside.mcraw").path))
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
    }

    func testPurgingExplicitTrashDestinationsLeavesOtherTrashAndNewOriginalAlone() throws {
        let a = try file("reject.mcraw")
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([a], using: fakeTrash(trash))
        let unrelated = try file("unrelated.mcraw", in: trash)
        let replacement = try file("reject.mcraw", bytes: 99)
        let result = FileOps.deletePermanently(moved.compactMap(\.destination))
        XCTAssertTrue(result.allSatisfy(\.ok))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        XCTAssertEqual(try Data(contentsOf: replacement).count, 99)
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved[0].destination!.path))
        XCTAssertFalse(FileOps.restore(moved)[0].ok)
    }

    func testPermanentDeleteRefusesAChangedFileAfterConfirmationSnapshot() throws {
        let file = try file("reject.mcraw", bytes: 128)
        let expected = try FileOps.identity(of: file)
        try FileManager.default.moveItem(at: file, to: root.appendingPathComponent("old.mcraw"))
        try Data(repeating: 5, count: 128).write(to: file)
        let results = FileOps.deletePermanently([file], expected: [file: expected])
        XCTAssertFalse(results[0].ok)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let noSnapshot = FileOps.deletePermanently([file], expected: [:])
        XCTAssertFalse(noSnapshot[0].ok)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testTrashingAndRestoringAFolderTakesItsContentsWithIt() throws {
        let folder = root.appendingPathComponent("20261129")
        _ = try file("a.mcraw", in: folder)
        _ = try file("b.mcraw", in: folder)
        let trash = root.appendingPathComponent("Trash")
        let moved = FileOps.trash([folder], using: fakeTrash(trash))
        XCTAssertTrue(moved[0].ok)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let back = FileOps.restore(moved)
        XCTAssertTrue(back[0].ok)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("a.mcraw").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("b.mcraw").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: trash.appendingPathComponent("20261129").path))
    }

    // MARK: rename

    func testRenameAFolder() throws {
        let folder = root.appendingPathComponent("20261129")
        _ = try file("a.mcraw", in: folder)
        let renamed = try FileOps.rename(folder, to: "Take 3 — courtyard")
        XCTAssertEqual(renamed.lastPathComponent, "Take 3 — courtyard")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.appendingPathComponent("a.mcraw").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    /// A movie keeps its extension when the new name does not carry one: `.mov` is what makes the catalogue
    /// read it as a DirectLog recording at all.
    func testRenamingAFileKeepsItsExtension() throws {
        let a = try file("261129_172301_VIDEO_117mm.mov")
        let renamed = try FileOps.rename(a, to: "courtyard take 1")
        XCTAssertEqual(renamed.lastPathComponent, "courtyard take 1.mov")
        let explicit = try FileOps.rename(renamed, to: "courtyard take 2.mov")
        XCTAssertEqual(explicit.lastPathComponent, "courtyard take 2.mov")
    }

    func testNamesThatAreNotNamesAreRefused() throws {
        let a = try file("a.mcraw")
        for bad in ["", "   ", "..", ".", "a/b", "a:b"] {
            XCTAssertFalse(FileOps.isValidName(bad), bad)
            XCTAssertThrowsError(try FileOps.rename(a, to: bad), bad)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path), "a refused rename changes nothing")
    }

    func testRenameRefusesToOverwriteASibling() throws {
        let a = try file("a.mcraw"), b = try file("b.mcraw")
        XCTAssertThrowsError(try FileOps.rename(a, to: "b.mcraw"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: b.path))
    }

    // MARK: the catalogue's path rewrite

    func testRewritingPathsAfterAFolderRename() {
        let folder = "/Volumes/VAULT/Raw Footage/20261129"
        let renamed = "/Volumes/VAULT/Raw Footage/20261129 — courtyard"
        let paths = ["/Volumes/VAULT/Raw Footage/20261129/261129_172301_VIDEO_117mm.mov",
                     "/Volumes/VAULT/Raw Footage/20261129/261129_172301_VIDEO_117mm.mcraw",
                     "/Volumes/VAULT/Raw Footage/20261129x/other.mcraw",
                     "/Volumes/VAULT/Raw Footage/20261130/elsewhere.mcraw"]
        let map = FileOps.rewrittenPaths(afterRenaming: folder, to: renamed, among: paths)
        XCTAssertEqual(map.count, 2, "the similarly-named sibling must not be swept up")
        XCTAssertEqual(map[paths[0]], renamed + "/261129_172301_VIDEO_117mm.mov")
        XCTAssertEqual(map[paths[1]], renamed + "/261129_172301_VIDEO_117mm.mcraw")
    }

    func testRewritingATrailingSlashFolderName() {
        let map = FileOps.rewrittenPaths(afterRenaming: "/a/b/", to: "/a/c/", among: ["/a/b/x.mcraw"])
        XCTAssertEqual(map["/a/b/x.mcraw"], "/a/c/x.mcraw")
    }

    func testNothingToRewriteWhenTheNameIsUnchanged() {
        XCTAssertTrue(FileOps.rewrittenPaths(afterRenaming: "/a/b", to: "/a/b", among: ["/a/b/x"]).isEmpty)
        XCTAssertTrue(FileOps.rewrittenPaths(afterRenaming: "/a/b", to: "/a/c", among: ["/other/x"]).isEmpty)
    }

    // MARK: the catalogue side of a delete

    func testForgetRemovesTheRowAndItsPoster() throws {
        let catalogURL = root.appendingPathComponent("c.db")
        let cat = try Catalog(url: catalogURL)
        let clip = Clip(id: 0, path: root.appendingPathComponent("a.mcraw").path, fingerprint: "",
                        volume: "TEST", fileSize: 10, mtime: 1, shotAt: nil, containerVersion: 1,
                        numFrames: 2, durationS: nil, fps: nil, width: 0, height: 0, iso: nil, lensMM: nil,
                        aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil,
                        orientation: nil, deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
                        hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false,
                        gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
        let id = try cat.upsert(.init(clip: clip, frames: []))
        let poster = VaultPaths.posterURL(id)
        try? FileManager.default.createDirectory(at: poster.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try Data([0xFF]).write(to: poster)

        try cat.forget(clipId: id)
        XCTAssertTrue(try cat.find(limit: 10).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: poster.path))
    }

    func testForgettingAVolumeTakesOnlyThatVolumesRows() throws {
        let cat = try Catalog(url: root.appendingPathComponent("v.db"))
        func seed(_ name: String, volume: String) throws -> Int64 {
            let clip = Clip(id: 0, path: root.appendingPathComponent(name).path, fingerprint: "",
                            volume: volume, fileSize: 10, mtime: 1, shotAt: nil, containerVersion: 1,
                            numFrames: 2, durationS: nil, fps: nil, width: 0, height: 0, iso: nil, lensMM: nil,
                            aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil,
                            orientation: nil, deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
                            hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false,
                            gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
            return try cat.upsert(.init(clip: clip, frames: []))
        }
        let gone1 = try seed("g1.mcraw", volume: "GONE")
        let gone2 = try seed("g2.mcraw", volume: "GONE")
        _ = try seed("kept.mcraw", volume: "KEPT")

        let removed = try cat.forget(volume: "GONE")
        XCTAssertEqual(removed, 2)
        XCTAssertEqual(try cat.find(limit: 10).map(\.volume), ["KEPT"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: VaultPaths.posterURL(gone1).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: VaultPaths.posterURL(gone2).path))

        // Idempotent: a second pass over a drive that is no longer there removes nothing.
        XCTAssertEqual(try cat.forget(volume: "GONE"), 0)
        XCTAssertEqual(try cat.find(limit: 10).count, 1)
    }

    /// `present` follows the file: a row whose file was deleted outside the app stops being listed, and
    /// comes back when the file does. The drive has to be attached for that to be a fact rather than a
    /// guess — `isGone` owns that distinction.
    func testPresenceFollowsFilesOnDisk() throws {
        let cat = try Catalog(url: root.appendingPathComponent("p.db"))
        func seed(_ name: String) throws -> Int64 {
            let clip = Clip(id: 0, path: root.appendingPathComponent(name).path, fingerprint: "",
                            volume: "DISK", fileSize: 10, mtime: 1, shotAt: nil, containerVersion: 1,
                            numFrames: 2, durationS: nil, fps: nil, width: 0, height: 0, iso: nil, lensMM: nil,
                            aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil,
                            orientation: nil, deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
                            hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false,
                            gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil, present: true, indexedAt: 0)
            return try cat.upsert(.init(clip: clip, frames: []))
        }
        let here = try seed("here.mcraw")
        let gone = try seed("gone.mcraw")
        FileManager.default.createFile(atPath: root.appendingPathComponent("here.mcraw").path, contents: Data())

        let marked = try cat.markMissing()
        XCTAssertEqual(marked.marked, 1)
        XCTAssertEqual(marked.restored, 0)
        let rows = try cat.find(limit: 10)
        XCTAssertEqual(rows.first { $0.id == here }?.present, true)
        XCTAssertEqual(rows.first { $0.id == gone }?.present, false)
        XCTAssertEqual(try cat.missingCounts(), ["DISK": 1])
        // Marking again changes nothing: it is a statement about the disk, not a running tally.
        XCTAssertEqual(try cat.markMissing().marked, 0)

        FileManager.default.createFile(atPath: root.appendingPathComponent("gone.mcraw").path, contents: Data())
        XCTAssertEqual(try cat.markMissing().restored, 1)
        XCTAssertTrue(try cat.missingCounts().isEmpty)

        try FileManager.default.removeItem(at: root.appendingPathComponent("gone.mcraw"))
        _ = try cat.markMissing()
        XCTAssertEqual(try cat.removeMissing(volume: "DISK"), 1)
        XCTAssertEqual(try cat.find(limit: 10).map(\.id), [here])
    }
}
