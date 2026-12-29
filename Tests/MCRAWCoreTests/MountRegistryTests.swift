import XCTest
@testable import MCRAWCore

/// Mount discovery reads the kernel mount table, so its parser has to be exact: a mount that goes
/// unrecognised looks like a clip that silently failed, and a stale directory must not be reported as usable.
final class MountRegistryTests: XCTestCase {

    /// Leftover mount folders are cleared with rmdir: an empty one goes, one holding anything stays.
    func testRemoveEmptyKeepsFoldersWithContents() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("stale-\(UUID().uuidString)")
        let empty = root.appendingPathComponent("clip_a__0123456789")
        let full = root.appendingPathComponent("clip_b__abcdef0123")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: full, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: full.appendingPathComponent("keep.txt"))
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(MountRegistry.removeEmpty([empty, full]), ["clip_a__0123456789"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: empty.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: full.appendingPathComponent("keep.txt").path))
    }

    private let root = URL(fileURLWithPath: "/Users/test/mcraw4vulkan")

    private let table = """
    /dev/disk3s1s1 on / (apfs, sealed, local, read-only, journaled)
    map auto_home on /System/Volumes/Data/home (autofs, automounted, nobrowse)
    macfuse://36D35423-E66E-4930-B621-BA72AF7C51DA on /Users/test/mcraw4vulkan/251213_170130_EotE_117mm__30ddfed2b5 (macfuse, nodev, nosuid, noowners, noatime, fskit, mounted by test)
    macfuse://36D35423-E66E-4930-B621-BA72AF7C51DB on /Users/test/mcraw4vulkan/251213_172429_EotE_117mm__029c349f87 (macfuse, nodev, noatime, fskit, mounted by test)
    """

    func testParsesEveryMountUnderTheRoot() {
        let points = MountRegistry.parseMountPoints(from: table, root: root)
        XCTAssertEqual(points.count, 2)
        XCTAssertEqual(points[0].lastPathComponent, "251213_170130_EotE_117mm__30ddfed2b5")
        XCTAssertEqual(points[1].lastPathComponent, "251213_172429_EotE_117mm__029c349f87")
    }

    func testIgnoresMountsOutsideTheRoot() {
        let other = URL(fileURLWithPath: "/Users/someone-else/mcraw4vulkan")
        XCTAssertTrue(MountRegistry.parseMountPoints(from: table, root: other).isEmpty)
    }

    func testIgnoresOrdinaryVolumesAndUnrelatedPaths() {
        // A path under the root without the "__hash" suffix is not one of our mounts.
        let mixed = """
        macfuse://X on /Users/test/mcraw4vulkan/exported_proxies (macfuse, nodev)
        macfuse://Y on /Users/test/mcraw4vulkan/stem__abc (macfuse, nodev)
        """
        let points = MountRegistry.parseMountPoints(from: mixed, root: root)
        XCTAssertEqual(points.map(\.lastPathComponent), ["stem__abc"])
    }

    func testStemStripsTheHashSuffix() {
        let url = URL(fileURLWithPath: "/Users/test/mcraw4vulkan/251213_170130_EotE_117mm__30ddfed2b5")
        XCTAssertEqual(MountRegistry.stem(fromMountPoint: url), "251213_170130_EotE_117mm")
    }

    func testStemIsNilWithoutTheSeparator() {
        XCTAssertNil(MountRegistry.stem(fromMountPoint: URL(fileURLWithPath: "/Users/test/mcraw4vulkan/plain")))
    }

    /// The directory name carries the stem, so a mount joins back to the catalogue clip whose filename
    /// matches. Anything else and the list shows unnamed entries.
    func testStemMatchesCatalogueFilename() {
        let url = URL(fileURLWithPath: "/Users/test/mcraw4vulkan/260627_224853_VIDEO_23mm__88b73b83a243")
        let stem = MountRegistry.stem(fromMountPoint: url)
        let clipFile = "/Volumes/STUDIO/20260628 - Library Bar/260627_224853_VIDEO_23mm.mcraw"
        XCTAssertEqual(stem, ((clipFile as NSString).lastPathComponent as NSString).deletingPathExtension)
    }
}
