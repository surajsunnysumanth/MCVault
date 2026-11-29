import XCTest
@testable import MCRAWCore

/// Everything here runs against a sandbox directory via `MCVAULT_HOME`, so the real poster cache and
/// catalogue are never touched by a test.
final class CacheStoreTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        setenv("MCVAULT_HOME", home.path, 1)
    }

    override func tearDownWithError() throws {
        unsetenv("MCVAULT_HOME")
        try? FileManager.default.removeItem(at: home)
    }

    private func writePoster(_ id: Int, bytes: Int = 10) throws {
        let dir = VaultPaths.posters
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: bytes).write(to: dir.appendingPathComponent("\(id).jpg"))
    }

    func testReportCountsPostersAndLegacyDumps() throws {
        try writePoster(1, bytes: 100)
        try writePoster(2, bytes: 50)
        try Data(repeating: 0, count: 30).write(to: home.appendingPathComponent("last-frame.bgra"))

        let r = CacheStore.report()
        XCTAssertEqual(r.posterCount, 2)
        XCTAssertEqual(r.posterBytes, 150)
        XCTAssertEqual(r.dumpCount, 1)
        XCTAssertEqual(r.dumpBytes, 30)
        XCTAssertEqual(r.totalBytes, 180)
    }

    func testClearPostersLeavesDataAlone() throws {
        try writePoster(1)
        try FileManager.default.createDirectory(at: VaultPaths.luts, withIntermediateDirectories: true)
        try Data().write(to: VaultPaths.luts.appendingPathComponent("standard-v3.cube"))
        try Data().write(to: VaultPaths.catalogue)

        let removed = CacheStore.clearPosters()
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(CacheStore.report().posterCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: VaultPaths.luts
            .appendingPathComponent("standard-v3.cube").path), "LUTs are assets, not cache")
        XCTAssertTrue(FileManager.default.fileExists(atPath: VaultPaths.catalogue.path))
    }

    func testClearDumpsRemovesLegacyAndDirectory() throws {
        try Data(repeating: 0, count: 4).write(to: home.appendingPathComponent("last-frame.nv12"))
        let dumps = VaultPaths.frameDumps
        try FileManager.default.createDirectory(at: dumps, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 4).write(to: dumps.appendingPathComponent("first-frame.bgra"))

        XCTAssertEqual(CacheStore.clearDumps(), 2)
        let r = CacheStore.report()
        XCTAssertEqual(r.dumpCount, 0)
        XCTAssertEqual(r.dumpBytes, 0)
    }

    func testRelocateMovesPostersAndPersistsChoice() throws {
        try writePoster(7)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-cachedest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dest) }

        let moved = try CacheStore.relocate(to: dest)
        XCTAssertEqual(moved, 1)
        XCTAssertTrue(VaultPaths.isCacheRelocated)
        XCTAssertEqual(VaultPaths.cacheRoot.standardizedFileURL, dest.standardizedFileURL)
        XCTAssertEqual(VaultPaths.posters.standardizedFileURL,
                       dest.appendingPathComponent("thumbs").standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: dest.appendingPathComponent("thumbs/7.jpg").path))
        XCTAssertEqual(CacheStore.report().posterCount, 1, "the report follows the new location")

        try CacheStore.relocateToDefault()
        XCTAssertFalse(VaultPaths.isCacheRelocated)
        XCTAssertTrue(FileManager.default.fileExists(atPath: VaultPaths.posterURL(7).path))
    }

    func testRelocateRefusesAFolderInsideTheDataRoot() throws {
        let inside = home.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        XCTAssertThrowsError(try CacheStore.relocate(to: inside)) { error in
            XCTAssertTrue("\(error)".contains("inside"), "got: \(error)")
        }
        XCTAssertFalse(VaultPaths.isCacheRelocated)
    }

    func testRelocateRefusesAMissingFolder() {
        XCTAssertThrowsError(try CacheStore.relocate(to: home.appendingPathComponent("nope")))
    }

    func testPosterURLFollowsTheCacheRoot() throws {
        try writePoster(3)
        let before = VaultPaths.posterURL(3)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("mcvault-cachedest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dest) }
        try CacheStore.relocate(to: dest)
        XCTAssertNotEqual(before, VaultPaths.posterURL(3))
        XCTAssertTrue(VaultPaths.posterURL(3).path.hasPrefix(dest.path))
    }
}
