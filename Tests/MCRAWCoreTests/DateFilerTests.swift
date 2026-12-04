import XCTest
@testable import MCRAWCore

/// A move into the archive used to drop clips loose beside the dated folders the owner had made, while an
/// offload filed them correctly — the two paths have to agree.
final class DateFilerTests: XCTestCase {
    private func tempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("datefiler-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testPlansOnlyLooseDatedClips() throws {
        let root = try tempRoot()
        let fm = FileManager.default
        for name in ["261128_102920_VIDEO_117mm.mcraw", "261128_133127_VIDEO_63mm.mcraw"] {
            fm.createFile(atPath: root.appendingPathComponent(name).path, contents: Data())
        }
        fm.createFile(atPath: root.appendingPathComponent("notes.txt").path, contents: Data())
        try fm.createDirectory(at: root.appendingPathComponent("20261127"), withIntermediateDirectories: true)
        fm.createFile(atPath: root.appendingPathComponent("20261127/261127_070050_VIDEO_117mm.mcraw").path,
                      contents: Data())

        let plan = DateFiler.plan(root: root)
        XCTAssertEqual(plan.count, 2, "only loose .mcraw files, never ones already filed")
        XCTAssertTrue(plan.allSatisfy { $0.to.deletingLastPathComponent().lastPathComponent == "20261128" })
        XCTAssertFalse(plan.contains { $0.collides })
    }

    func testAppliesAndReportsCollisions() throws {
        let root = try tempRoot()
        let fm = FileManager.default
        let loose = root.appendingPathComponent("261128_102920_VIDEO_117mm.mcraw")
        fm.createFile(atPath: loose.path, contents: Data("clip".utf8))

        let moved = try DateFiler.file(root: root)
        XCTAssertEqual(moved.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: loose.path))
        let filed = root.appendingPathComponent("20261128/261128_102920_VIDEO_117mm.mcraw")
        XCTAssertTrue(fm.fileExists(atPath: filed.path))

        // A second file with the same name must be reported, not clobbered.
        fm.createFile(atPath: loose.path, contents: Data("other".utf8))
        XCTAssertEqual(DateFiler.plan(root: root).first?.collides, true)
        XCTAssertEqual(try DateFiler.file(root: root).count, 0)
        XCTAssertEqual(try String(contentsOf: filed, encoding: .utf8), "clip")
    }

    func testMoveNamesFollowTheSameRuleAsAnOffload() throws {
        let root = try tempRoot()
        let source = URL(fileURLWithPath: "/tmp/261128_102920_VIDEO_117mm.mcraw")
        let filedURL = MoveNaming.filedTarget(for: source, in: root, organiseByDate: true, day: nil)
        XCTAssertEqual(filedURL.deletingLastPathComponent().lastPathComponent, "20261128")
        XCTAssertEqual(filedURL.lastPathComponent, "261128_102920_VIDEO_117mm.mcraw")

        // Opting out keeps the old behaviour for anyone who wants a flat folder.
        let flat = MoveNaming.filedTarget(for: source, in: root, organiseByDate: false, day: nil)
        XCTAssertEqual(flat.path, root.appendingPathComponent(source.lastPathComponent).path)

        // A name with no usable date is left alone rather than guessed at.
        let odd = URL(fileURLWithPath: "/tmp/VIDEO_117mm.mcraw")
        XCTAssertEqual(MoveNaming.filedTarget(for: odd, in: root, organiseByDate: true, day: nil).path,
                       root.appendingPathComponent(odd.lastPathComponent).path)
    }
}
