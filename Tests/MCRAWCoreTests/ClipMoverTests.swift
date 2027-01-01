import XCTest
@testable import MCRAWCore

final class ClipMoverTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-move-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func clip(_ path: String, id: Int64 = 0, present: Bool = true, fingerprint: String = "") -> Clip {
        Clip(id: id, path: path, fingerprint: fingerprint, volume: "V", fileSize: 1, mtime: 0, shotAt: nil,
             containerVersion: 1, numFrames: 1, durationS: nil, fps: nil, width: 0, height: 0, iso: nil,
             lensMM: nil, aperture: nil, exposureNs: nil, focusDistance: nil, isBinned: nil, cfa: nil,
             orientation: nil, deviceModel: nil, cameraId: nil, appVersion: nil, captureMode: nil,
             hasAudio: false, audioRate: nil, audioChannels: nil, hasGyro: false, hasAccel: false,
             gpsLat: nil, gpsLon: nil, gpsAlt: nil, numSegments: nil, present: present, indexedAt: 0)
    }

    private func write(_ name: String, _ text: String, in folder: URL? = nil) throws -> URL {
        let f = folder ?? dir!
        try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        let url = f.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    /// Environment with no mounts and no cloud placeholders, unless a test says otherwise.
    private func env(_ sameVolume: @escaping VolumeTest = { _, _ in true }) -> ClipMover.Environment {
        var e = ClipMover.Environment()
        e.sameVolume = sameVolume
        e.mountedStems = { [] }
        e.isDataless = { _ in false }
        e.journalURL = dir.appendingPathComponent("moves.json")
        return e
    }

    // MARK: naming

    func testTargetKeepsTheNameAndTemporaryIsHiddenBesideIt() {
        let target = MoveNaming.target(for: URL(fileURLWithPath: "/a/b/C1.mcraw"), in: URL(fileURLWithPath: "/x/y"))
        XCTAssertEqual(target.path, "/x/y/C1.mcraw")
        let temp = MoveNaming.temporary(for: target, token: "abcdef1234")
        XCTAssertEqual(temp.deletingLastPathComponent().path, "/x/y", "publish must be a same-directory rename")
        XCTAssertTrue(temp.lastPathComponent.hasPrefix("."), "hidden, so the scanner skips it")
        XCTAssertNotEqual(temp.pathExtension.lowercased(), "mcraw", "a partial copy must never be indexed")
        XCTAssertTrue(MoveNaming.isTemporary(temp.lastPathComponent))
        XCTAssertNotEqual(MoveNaming.temporary(for: target).path, MoveNaming.temporary(for: target).path)
    }

    func testCollisionKeyIsCaseInsensitive() {
        XCTAssertEqual(MoveNaming.collisionKey(URL(fileURLWithPath: "/x/Take.MCRAW")),
                       MoveNaming.collisionKey(URL(fileURLWithPath: "/x/take.mcraw")))
    }

    /// An MLV name (`M04-0029`) carries no date, so a move has to take the day from the clip itself. It used
    /// to land loose beside the dated folders while every other kind was filed.
    func testMlvWithoutDateInNameFilesUnderItsFileDate() throws {
        let stamp: TimeInterval = 1_796_324_454   // 2026-12-03 12:00 UTC
        let source = try write("M04-0029.MLV", "frames")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: stamp)],
                                             ofItemAtPath: source.path)
        var mlv = clip(source.path, id: 1)
        mlv.kind = .mlv
        mlv.mtime = stamp
        let dest = dir.appendingPathComponent("archive")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let planned = ClipMover.plan([mlv], to: dest, env: env())
        guard case .move(let target, _) = planned.first?.decision else {
            return XCTFail("MLV move was not planned: \(String(describing: planned.first?.decision))")
        }
        let day = try XCTUnwrap(DateFolderOrganiser.folderName(forTimestamp: stamp))
        XCTAssertEqual(target.deletingLastPathComponent().lastPathComponent, day)
        XCTAssertEqual(target.lastPathComponent, "M04-0029.MLV")
    }

    // MARK: volume decision

    func testStrategyFollowsTheVolumeTest() {
        let src = URL(fileURLWithPath: "/a/c.mcraw"), dst = URL(fileURLWithPath: "/b")
        XCTAssertEqual(MoveStrategy.decide(source: src, destinationFolder: dst, sameVolume: { _, _ in true }), .rename)
        XCTAssertEqual(MoveStrategy.decide(source: src, destinationFolder: dst, sameVolume: { _, _ in false }), .copyVerifyDelete)
    }

    func testSimulatedVolumesSplitByRootAndResolveSymlinks() {
        let test = Volumes.simulated(roots: [URL(fileURLWithPath: "/tmp/volA"), URL(fileURLWithPath: "/tmp/volB")],
                                     otherwise: { _, _ in true })
        XCTAssertTrue(test(URL(fileURLWithPath: "/tmp/volA/x"), URL(fileURLWithPath: "/tmp/volA/y/z")))
        XCTAssertFalse(test(URL(fileURLWithPath: "/tmp/volA/x"), URL(fileURLWithPath: "/tmp/volB")))
        // /tmp is a symlink to /private/tmp: both spellings are the same simulated volume.
        XCTAssertTrue(test(URL(fileURLWithPath: "/private/tmp/volA/x"), URL(fileURLWithPath: "/tmp/volA")))
        XCTAssertFalse(test(URL(fileURLWithPath: "/tmp/volAB/x"), URL(fileURLWithPath: "/tmp/volA")),
                       "prefix match must stop at a path component")
        XCTAssertTrue(test(URL(fileURLWithPath: "/usr"), URL(fileURLWithPath: "/etc")), "outside every root → fallback")
    }

    func testSystemVolumeTestSeesOneVolumeForTwoTempDirs() {
        let a = dir.appendingPathComponent("a"), b = dir.appendingPathComponent("b/not-yet")
        XCTAssertTrue(Volumes.system(a, b))
    }

    // MARK: plan

    func testPlanRefusesUnsafeAndSkipsCollisions() throws {
        let src = dir.appendingPathComponent("src"), dst = dir.appendingPathComponent("dst")
        let ok = try write("ok.mcraw", "1", in: src)
        let taken = try write("taken.mcraw", "2", in: src)
        _ = try write("taken.mcraw", "other", in: dst)
        let dupA = try write("Same.mcraw", "3", in: src)
        let dupB = try write("same.mcraw", "4", in: src.appendingPathComponent("sub"))
        let mounted = try write("mounted.mcraw", "5", in: src)
        let cloud = try write("cloud.mcraw", "6", in: src)

        var e = env({ _, _ in false })
        e.mountedStems = { ["mounted"] }
        e.isDataless = { $0.hasSuffix("cloud.mcraw") }
        let plan = ClipMover.plan([clip(ok.path, id: 1), clip(taken.path, id: 2), clip(dupA.path, id: 3),
                                   clip(dupB.path, id: 4), clip(mounted.path, id: 5), clip(cloud.path, id: 6),
                                   clip(src.appendingPathComponent("gone.mcraw").path, id: 7),
                                   clip(ok.path, id: 8, present: false)], to: dst, env: e)
        let byId = Dictionary(uniqueKeysWithValues: plan.map { ($0.clipId, $0.decision) })

        XCTAssertEqual(byId[1], .move(target: dst.appendingPathComponent("ok.mcraw"), strategy: .copyVerifyDelete))
        guard case .keepDestination(let existingTarget)? = byId[2] else {
            return XCTFail("an existing destination is checked for a safe source removal on move")
        }
        XCTAssertEqual(existingTarget, dst.appendingPathComponent("taken.mcraw"))
        XCTAssertEqual(byId[3], .move(target: dst.appendingPathComponent("Same.mcraw"), strategy: .copyVerifyDelete))
        guard case .skip(let dupWhy)? = byId[4] else { return XCTFail("second clip with the same name must be a skip") }
        XCTAssertTrue(dupWhy.contains("also named"))
        for id: Int64 in [5, 6, 7, 8] {
            guard case .refuse? = byId[id] else { return XCTFail("clip \(id) should be refused, got \(String(describing: byId[id]))") }
        }
    }

    func testPlanRefusesMovingIntoTheSameFolderEvenViaASymlinkSpelling() throws {
        let f = try write("c.mcraw", "x")
        let viaPrivate = URL(fileURLWithPath: Volumes.canonicalPath(dir))
        let plan = ClipMover.plan([clip(f.path, id: 1)], to: viaPrivate, env: env())
        guard case .refuse(let why) = plan[0].decision else { return XCTFail("\(plan[0].decision)") }
        XCTAssertTrue(why.contains("onto itself"))
    }

    // MARK: existing destination

    /// The complaint: a move of a clip that already exists in the destination just skipped, leaving the
    /// source behind with no way to clear it. An identical duplicate is now a completed move.
    func testMoveOfAnIdenticalDestinationRemovesTheSourceAndAdoptsTheExistingFile() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("move.db"))
        let srcFolder = dir.appendingPathComponent("src")
        let dst = dir.appendingPathComponent("dst")
        let src = try write("take.mcraw", "pixels", in: srcFolder)
        let existing = try write("take.mcraw", "pixels", in: dst)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_700_000_000)],
                                             ofItemAtPath: src.path)
        let id = try cat.upsert(.init(clip: clip(src.path), frames: []))
        try cat.updateMeta(clipId: id, rating: 5, tags: .some("keep,beach"), notes: .some("the one"))
        let e = env()

        let planned = ClipMover.plan([try XCTUnwrap(cat.clip(id: id))], to: dst, env: e)
        guard case .keepDestination(let target)? = planned.first?.decision else {
            return XCTFail("an existing destination must be a verifiable move, not a skip")
        }
        XCTAssertEqual(target, existing)

        let report = ClipMover.move(clipIds: [id], to: dst, catalog: cat, env: e)
        XCTAssertEqual(report.moved.count, 1, report.lines.joined(separator: "\n"))
        XCTAssertEqual(report.skipped.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path), "the source is gone after the move")
        XCTAssertEqual(try String(contentsOf: existing), "pixels", "the pre-existing destination is untouched")
        XCTAssertEqual(try cat.clip(id: id)?.path, existing.path)
        XCTAssertEqual(try cat.clip(id: id)?.rating, 5)
        XCTAssertEqual(try cat.clip(id: id)?.tags, "keep,beach")

        let journal = try XCTUnwrap(try MoveJournal.load(from: e.journalURL))
        XCTAssertEqual(journal.entries.map(\.kind), ["dedupe"])

        let undo = ClipMover.undoLast(catalog: cat, env: e)
        XCTAssertEqual(undo.moved.count, 1, undo.lines.joined(separator: "\n"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path), "undo restores the source")
        XCTAssertTrue(FileManager.default.fileExists(atPath: existing.path), "undo never deletes the original destination")
        XCTAssertEqual(try String(contentsOf: src), "pixels")
        XCTAssertEqual(try cat.clip(id: id)?.path, src.path)
        XCTAssertEqual(FileStamp.of(src.path)?.mtime, 1_700_000_000, "undo restores the source stamp")
    }

    /// A same-named file with different bytes is not a duplicate; the source must survive.
    func testMoveOfADifferentDestinationKeepsTheSource() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("move.db"))
        let src = try write("take.mcraw", "source", in: dir.appendingPathComponent("src"))
        let dst = dir.appendingPathComponent("dst")
        let existing = try write("take.mcraw", "different", in: dst)
        let id = try cat.upsert(.init(clip: clip(src.path), frames: []))
        let e = env()

        let report = ClipMover.move(clipIds: [id], to: dst, catalog: cat, env: e)
        XCTAssertEqual(report.skipped.count, 1, report.lines.joined(separator: "\n"))
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
        XCTAssertEqual(try String(contentsOf: existing), "different")
        XCTAssertEqual(try cat.clip(id: id)?.path, src.path)
        XCTAssertFalse(ClipMover.canUndo(journalURL: e.journalURL))
    }

    // MARK: file primitive

    func testCopyVerifiedNeverClobbers() throws {
        let src = try write("a.mcraw", "new bytes")
        let dst = try write("a.mcraw", "precious", in: dir.appendingPathComponent("d"))
        XCTAssertThrowsError(try SafeFile.copyVerified(src, to: dst)) { err in
            guard case MoveError.collision = err else { return XCTFail("\(err)") }
        }
        XCTAssertEqual(try String(contentsOf: dst), "precious")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dst.deletingLastPathComponent().path), ["a.mcraw"])
    }

    func testRenameNeverClobbers() throws {
        let src = try write("a.mcraw", "new")
        let dst = try write("a.mcraw", "precious", in: dir.appendingPathComponent("d"))
        XCTAssertThrowsError(try SafeFile.move(src, to: dst, strategy: .rename))
        XCTAssertEqual(try String(contentsOf: dst), "precious")
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
    }

    func testCrossVolumeMoveCopiesVerifiesAndRemovesSource() throws {
        let src = try write("a.mcraw", String(repeating: "z", count: 100_000))
        let mtime = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: mtime], ofItemAtPath: src.path)
        let folder = dir.appendingPathComponent("other")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent("a.mcraw")
        let stamp = try SafeFile.move(src, to: target, strategy: .copyVerifyDelete, hashLimit: 10)  // exercise sampling
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
        XCTAssertEqual(stamp, FileStamp(size: 100_000, mtime: 1_700_000_000))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["a.mcraw"])
    }

    // MARK: annotations

    func testAnnotationMergeKeepsThePrimaryAndFillsGaps() {
        let mine = ClipAnnotations(rating: 4, flag: 0, label: nil, tags: "interview", notes: "",
                                   rotation: 90, rotationOverride: nil)
        let theirs = ClipAnnotations(rating: 2, flag: -1, label: "red", tags: "Dusk,interview", notes: "old note",
                                     rotation: 180, rotationOverride: 270)
        let merged = mine.filling(from: theirs)
        XCTAssertEqual(merged.rating, 4, "a set value is never overwritten")
        XCTAssertEqual(merged.flag, -1)
        XCTAssertEqual(merged.label, "red")
        XCTAssertEqual(merged.tags, "interview,dusk", "tags are a union, normalised")
        XCTAssertEqual(merged.notes, "old note")
        XCTAssertEqual(merged.rotation, 90, "rotation describes this row's poster and stays with it")
        XCTAssertEqual(merged.rotationOverride, 270)
        XCTAssertTrue(ClipAnnotations().isEmpty)
        XCTAssertFalse(merged.isEmpty)
    }

    func testRelocateKeepsIdAndFoldsAStaleRowAtTheDestination() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        let id = try cat.upsert(.init(clip: clip("/old/a.mcraw"), frames: [.init(index: 0, timestampNs: 1, offset: 2)]))
        try cat.updateMeta(clipId: id, rating: 5, tags: .some("keeper"))
        try cat.setRotationOverride(clipId: id, degrees: 90)
        let stale = try cat.upsert(.init(clip: clip("/new/a.mcraw"), frames: []))
        try cat.updateMeta(clipId: stale, label: .some("blue"), tags: .some("dusk"))

        try cat.relocate(clipId: id, to: "/new/a.mcraw", volume: "NEW", fileSize: 42, mtime: 7)

        let rows = try cat.find(order: "id", limit: 10)
        XCTAssertEqual(rows.count, 1, "exactly one row for the path")
        XCTAssertEqual(rows[0].id, id, "the id — and so the poster — is kept")
        XCTAssertEqual(rows[0].path, "/new/a.mcraw")
        XCTAssertEqual(rows[0].volume, "NEW")
        XCTAssertEqual(rows[0].fileSize, 42)
        XCTAssertEqual(rows[0].mtime, 7)
        let a = try XCTUnwrap(cat.annotations(clipId: id))
        XCTAssertEqual(a.rating, 5); XCTAssertEqual(a.label, "blue"); XCTAssertEqual(a.tags, "keeper,dusk")
        XCTAssertEqual(a.rotationOverride, 90); XCTAssertEqual(a.rotation, 90)
        XCTAssertEqual(try cat.frameTrace(clipId: id).count, 1, "the frame table stays with the row")
    }

    func testRescanOfAFileMovedInFinderIsAdoptedByTheOldRow() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        let old = try cat.upsert(.init(clip: clip("/disk1/a.mcraw", fingerprint: "fp1"), frames: []))
        try cat.updateMeta(clipId: old, rating: 3, notes: .some("hero"))
        _ = try cat.upsert(.init(clip: clip("/disk2/a.mcraw", fingerprint: "fp1"), frames: []))

        let adopted = try cat.adoptMovedFiles(newPaths: ["/disk2/a.mcraw"], isGone: { $0 == "/disk1/a.mcraw" })
        XCTAssertEqual(adopted.map(\.id), [old])
        let rows = try cat.find(order: "id", limit: 10)
        XCTAssertEqual(rows.map(\.id), [old])
        XCTAssertEqual(rows.first?.path, "/disk2/a.mcraw")
        XCTAssertEqual(rows.first?.rating, 3)
        XCTAssertEqual(rows.first?.notes, "hero")
    }

    func testAdoptionLeavesRealDuplicatesAlone() throws {
        // Both files still exist: that is a genuine second copy, not a move.
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        _ = try cat.upsert(.init(clip: clip("/disk1/a.mcraw", fingerprint: "fp1"), frames: []))
        _ = try cat.upsert(.init(clip: clip("/disk2/a.mcraw", fingerprint: "fp1"), frames: []))
        XCTAssertTrue(try cat.adoptMovedFiles(newPaths: ["/disk2/a.mcraw"], isGone: { _ in false }).isEmpty)
        XCTAssertEqual(try cat.find(limit: 10).count, 2)
    }

    // MARK: copy

    /// Copy is the sibling of move: the file stays, the duplicate is verified, the new row keeps the
    /// annotations, and the journal knows the file was created here so undo may delete it.
    func testCopyLeavesTheFileAndCarriesAnnotationsToANewRow() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("c.db"))
        let src = try write("take.mcraw", "pixels")
        let id = try cat.upsert(.init(clip: clip(src.path), frames: []))
        try cat.updateMeta(clipId: id, rating: 4, label: .some("Orange"), tags: .some("keep,beach"),
                           notes: .some("the one"), flag: .some(1))

        var e = env()
        e.index = { [unowned self] url in .init(clip: self.clip(url.path), frames: []) }
        let dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let report = ClipMover.copy(clipIds: [id], to: dest, catalog: cat, organiseByDate: false, env: e)
        XCTAssertEqual(report.moved.count, 1, report.lines.joined(separator: "\n"))
        XCTAssertEqual(report.verb, "copied")

        let rows = try cat.find(order: "id", limit: 10)
        XCTAssertEqual(rows.count, 2, "the copy is its own clip")
        let copy = try XCTUnwrap(rows.first { $0.id != id })
        XCTAssertEqual(copy.path, dest.appendingPathComponent("take.mcraw").path)
        XCTAssertEqual(try String(contentsOfFile: copy.path, encoding: .utf8), "pixels")
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path), "a copy leaves the original alone")
        XCTAssertEqual(copy.rating, 4)
        XCTAssertEqual(copy.label, "Orange")
        XCTAssertEqual(copy.tags, "keep,beach")
        XCTAssertEqual(copy.flag, 1)
        XCTAssertEqual(copy.notes, "the one")

        // Undo removes the file this batch created, and only that.
        let undone = ClipMover.undoLast(catalog: cat, env: e)
        XCTAssertEqual(undone.moved.count, 1)
        XCTAssertEqual(undone.title, "Undo copy")
        XCTAssertFalse(FileManager.default.fileExists(atPath: copy.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: src.path))
        XCTAssertEqual(try cat.find(limit: 10).map(\.id), [id])
        XCTAssertFalse(ClipMover.canUndo(journalURL: e.journalURL))
    }

    func testCopyIntoTheFolderItAlreadyLivesInIsOnlyASkip() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("c.db"))
        let a = try write("a.mcraw", "a"), b = try write("b.mcraw", "b")
        let ida = try cat.upsert(.init(clip: clip(a.path), frames: []))
        let idb = try cat.upsert(.init(clip: clip(b.path), frames: []))
        var e = env()
        e.index = { [unowned self] url in .init(clip: self.clip(url.path), frames: []) }
        let dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: b, to: dest.appendingPathComponent("b.mcraw"))
        // `a` copied into the folder it is already in; `b` already exists at the destination.
        let report = ClipMover.copy(clipIds: [ida, idb], to: dir, catalog: cat, organiseByDate: false, env: e)
        XCTAssertFalse(report.refused, "a duplicate is not a reason to stop the batch")
        XCTAssertEqual(report.skipped.count, 2)
        XCTAssertTrue(report.moved.isEmpty)
    }

    func testCopyRefusesTheWholeBatchWhenOneClipIsMissing() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("c.db"))
        let here = try write("here.mcraw", "x")
        let idHere = try cat.upsert(.init(clip: clip(here.path), frames: []))
        let idGone = try cat.upsert(.init(clip: clip(dir.appendingPathComponent("gone.mcraw").path), frames: []))
        var e = env()
        e.index = { [unowned self] url in .init(clip: self.clip(url.path), frames: []) }
        let dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)

        let report = ClipMover.copy(clipIds: [idHere, idGone], to: dest, catalog: cat, organiseByDate: false, env: e)
        XCTAssertTrue(report.refused)
        XCTAssertTrue(report.moved.isEmpty)
        XCTAssertEqual(report.refusals.count, 1)
        XCTAssertTrue(report.summary.contains("nothing copied"), report.summary)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("here.mcraw").path))
    }

    /// The duplicate stopped being a duplicate the moment it was edited; undo must not delete that work.
    func testUndoOfACopyLeavesAnEditedDuplicateAlone() throws {
        let cat = try Catalog(url: dir.appendingPathComponent("c.db"))
        let src = try write("take.mcraw", "pixels")
        let id = try cat.upsert(.init(clip: clip(src.path), frames: []))
        var e = env()
        e.index = { [unowned self] url in .init(clip: self.clip(url.path), frames: []) }
        let dest = dir.appendingPathComponent("dest")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        _ = ClipMover.copy(clipIds: [id], to: dest, catalog: cat, organiseByDate: false, env: e)

        let copyURL = dest.appendingPathComponent("take.mcraw")
        try Data("graded".utf8).write(to: copyURL)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 999)],
                                              ofItemAtPath: copyURL.path)

        let undone = ClipMover.undoLast(catalog: cat, env: e)
        XCTAssertTrue(undone.moved.isEmpty)
        XCTAssertEqual(undone.skipped.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: copyURL.path))
        XCTAssertEqual(try cat.find(limit: 10).count, 2, "its row stays with it")
    }

    func testACopyOnADetachedDiskIsNotGone() throws {
        // /Volumes/<disk> absent means unplugged, not moved: its row must survive a rescan of the other copy.
        XCTAssertFalse(Catalog.isGone("/Volumes/NoSuchDisk-\(UUID().uuidString)/clips/a.mcraw"))
        XCTAssertTrue(Catalog.isGone(dir.appendingPathComponent("moved-away.mcraw").path))
        XCTAssertFalse(Catalog.isGone(try write("here.mcraw", "x").path))
    }

    // MARK: journal

    func testJournalRoundTrip() throws {
        let url = dir.appendingPathComponent("j/moves.json")
        let j = MoveJournal(createdAt: 123, destination: "/dst",
                            entries: [.init(clipId: 7, from: "/a/x y.mcraw", to: "/dst/x y.mcraw",
                                            stamp: FileStamp(size: 10, mtime: 1_700_000_000.5))])
        try j.save(to: url)
        XCTAssertEqual(try MoveJournal.load(from: url), j)
        XCTAssertTrue(ClipMover.canUndo(journalURL: url))
        MoveJournal.clear(at: url)
        XCTAssertNil(try MoveJournal.load(from: url))
        XCTAssertFalse(ClipMover.canUndo(journalURL: url))
    }

    // MARK: end to end, in process

    func testMoveThenUndoAcrossSimulatedVolumes() throws {
        let volA = dir.appendingPathComponent("volA"), volB = dir.appendingPathComponent("volB")
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        let f = try write("c.mcraw", "payload", in: volA)
        let id = try cat.upsert(.init(clip: clip(f.path), frames: []))
        try cat.updateMeta(clipId: id, rating: 5, flag: 1)
        try FileManager.default.createDirectory(at: volB, withIntermediateDirectories: true)
        let e = env(Volumes.simulated(roots: [volA, volB]))

        let report = ClipMover.move(clipIds: [id], to: volB, catalog: cat, env: e)
        XCTAssertEqual(report.moved.count, 1, report.lines.joined(separator: "\n"))
        XCTAssertEqual(try cat.clip(id: id)?.path, volB.appendingPathComponent("c.mcraw").path)
        XCTAssertEqual(try MoveJournal.load(from: e.journalURL)?.entries.count, 1)

        let undo = ClipMover.undoLast(catalog: cat, env: e)
        XCTAssertEqual(undo.moved.count, 1, undo.lines.joined(separator: "\n"))
        XCTAssertEqual(try cat.clip(id: id)?.path, f.path)
        XCTAssertEqual(try cat.clip(id: id)?.rating, 5)
        XCTAssertEqual(try String(contentsOf: f), "payload")
        XCTAssertFalse(ClipMover.canUndo(journalURL: e.journalURL))
    }

    // MARK: MotionCam's links and MOVs

    /// A clip with a link and a self-contained MOV beside it, and a second drive to take it to.
    private func setting() throws -> (cat: Catalog, id: Int64, from: URL, to: URL, env: ClipMover.Environment) {
        func be<T: FixedWidthInteger>(_ v: T) -> Data { withUnsafeBytes(of: v.bigEndian) { Data($0) } }
        let from = dir.appendingPathComponent("volA"), to = dir.appendingPathComponent("volB")
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        let raw = try write("take.mcraw", "pixels", in: from)
        let link = try MCRAWLink.box(for: .init(rawPath: raw.path, rawFileSizeBytes: 6, frameCount: 48, fps: 24, width: 4096, height: 3072,
                                                cfa: nil, blackLevel: nil, whiteLevel: nil))
        try link.write(to: from.appendingPathComponent("take_MCRAW_LINK.mov"))
        let trailer = Data("MCRAWRAWPAYLOAD1MCRAWP01".utf8) + be(UInt32(2)) + be(UInt64(8)) + be(UInt64(6)) + be(UInt64(7))
        try (be(UInt32(14)) + Data("mdatpixels".utf8) + link + be(UInt32(8 + trailer.count)) + Data("uuid".utf8) + trailer)
            .write(to: from.appendingPathComponent("take_MCRAW.mov"))
        _ = try write("other_MCRAW_LINK.mov", "someone else's", in: from)
        let cat = try Catalog(url: dir.appendingPathComponent("t.db"))
        var e = env(Volumes.simulated(roots: [from, to]))
        e.index = { [unowned self] url in .init(clip: self.clip(url.path), frames: []) }
        return (cat, try cat.upsert(.init(clip: clip(raw.path), frames: [])), from, to, e)
    }

    /// Files only, by name: a move puts them in a folder for their day.
    private func names(_ folder: URL) throws -> [String] {
        try FileManager.default.subpathsOfDirectory(atPath: folder.path).filter { $0.contains(".") }.map { ($0 as NSString).lastPathComponent }.sorted()
    }
    private let all = ["other_MCRAW_LINK.mov", "take.mcraw", "take_MCRAW.mov", "take_MCRAW_LINK.mov"]

    func testOnlyWhatWasChosenGoesAlongAndUndoBringsItBack() throws {
        let t = try setting()
        let found = ClipCompanions.Tally(ofRaw: [t.from.appendingPathComponent("take.mcraw").path])
        XCTAssertEqual([found.links, found.movies], [1, 1])
        let choices: [(ClipCompanions, [String])] = [([], []), (.links, ["take_MCRAW_LINK.mov"]), (.movies, ["take_MCRAW.mov"]),
                                                     ([.links, .movies], ["take_MCRAW.mov", "take_MCRAW_LINK.mov"])]
        for (along, extras) in choices {
            var last: ClipMover.Progress?
            let moved = ClipMover.move(clipIds: [t.id], to: t.to, catalog: t.cat, along: along, env: t.env) { last = $0 }
            XCTAssertEqual(moved.along.map(\.name), extras, moved.lines.joined(separator: "\n"))
            XCTAssertEqual(try names(t.to), ["take.mcraw"] + extras)
            XCTAssertEqual(try names(t.from), all.filter { $0 != "take.mcraw" && !extras.contains($0) })
            XCTAssertEqual(moved.totalBytes, moved.doneBytes)
            XCTAssertEqual(last?.batchFraction, 1)
            let back = ClipMover.undoLast(catalog: t.cat, env: t.env)
            XCTAssertTrue(back.failed.isEmpty && back.skipped.isEmpty, back.lines.joined(separator: "\n"))
            XCTAssertEqual(try names(t.from), all)
            XCTAssertEqual(try names(t.to), [])

            let copied = ClipMover.copy(clipIds: [t.id], to: t.to, catalog: t.cat, organiseByDate: false, along: along, env: t.env)
            XCTAssertEqual(copied.along.map(\.name), extras)
            XCTAssertEqual(try names(t.to), ["take.mcraw"] + extras)
            XCTAssertEqual(try names(t.from), all)
            XCTAssertTrue(ClipMover.undoLast(catalog: t.cat, env: t.env).failed.isEmpty)
            XCTAssertEqual(try names(t.to), [])
            XCTAssertEqual(try t.cat.find(limit: 10).map(\.id), [t.id])
        }
    }

    func testALinkAlreadyThereIsNeverReplacedAndTheClipStillGoes() throws {
        let t = try setting()
        _ = try write("take_MCRAW_LINK.mov", "mine", in: t.to)
        let r = ClipMover.move(clipIds: [t.id], to: t.to, catalog: t.cat, along: .links, env: t.env)
        XCTAssertEqual([r.moved.count, r.skipped.count, r.along.count], [1, 1, 0])
        XCTAssertEqual(try String(contentsOf: t.to.appendingPathComponent("take_MCRAW_LINK.mov"), encoding: .utf8), "mine")
        XCTAssertTrue(try names(t.from).contains("take_MCRAW_LINK.mov"))
    }

    func testNothingGoesAlongWithAClipThatStays() throws {
        let t = try setting()
        _ = try write("take.mcraw", "different", in: t.to)
        let r = ClipMover.move(clipIds: [t.id], to: t.to, catalog: t.cat, along: [.links, .movies], env: t.env)
        XCTAssertEqual([r.moved.count, r.along.count], [0, 0])
        XCTAssertEqual(try names(t.from), all)
        XCTAssertEqual(try names(t.to), ["take.mcraw"])
    }
}
