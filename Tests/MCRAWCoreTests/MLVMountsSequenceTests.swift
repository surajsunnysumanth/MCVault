import XCTest
@testable import MCRAWCore

final class MLVMountsSequenceTests: XCTestCase {

    private func makeDir(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    private func touch(_ url: URL) throws {
        try Data().write(to: url)
    }

    func testSequenceFindsHelperLayoutAndAudio() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let clip = root.appendingPathComponent("M04-0029")
        try makeDir(clip)
        try touch(clip.appendingPathComponent("M04-0029_000000.dng"))
        try touch(clip.appendingPathComponent("M04-0029.wav"))
        defer { try? FileManager.default.removeItem(at: root) }

        let found = try XCTUnwrap(MLVMounts.sequence(root: root.path, stem: "M04-0029"))
        XCTAssertEqual(found.pattern, clip.appendingPathComponent("M04-0029_%06d.dng").path)
        XCTAssertEqual(found.audio, clip.appendingPathComponent("M04-0029.wav").path)
    }

    func testSequenceFindsResolveNamingLayout() throws {
        // mlv2Resolve mounts the same clip under a generated folder and prefix; the pattern must come from
        // the filename on disk, not from an assumed `<stem>_000000.dng`.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("M04-0029MLV_1_2026-12-04_0001_C0000")
        try makeDir(folder)
        try touch(folder.appendingPathComponent("M04-0029MLV_1_2026-12-04_0001_C0000_000000.dng"))
        try touch(folder.appendingPathComponent("M04-0029MLV_1_2026-12-04_0001_C0000.wav"))
        defer { try? FileManager.default.removeItem(at: root) }

        let found = try XCTUnwrap(MLVMounts.sequence(root: root.path, stem: "M04-0029"))
        XCTAssertEqual(found.pattern,
                       folder.appendingPathComponent("M04-0029MLV_1_2026-12-04_0001_C0000_%06d.dng").path)
        XCTAssertEqual(found.audio,
                       folder.appendingPathComponent("M04-0029MLV_1_2026-12-04_0001_C0000.wav").path)
    }

    func testSequenceIsNilWhenTheStemIsNotServed() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try makeDir(root)
        defer { try? FileManager.default.removeItem(at: root) }
        XCTAssertNil(MLVMounts.sequence(root: root.path, stem: "M99-9999"))
    }
}
