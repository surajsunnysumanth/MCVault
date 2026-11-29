import XCTest
@testable import MCRAWCore

/// The date rule is only worth anything if files actually land in the day folder, so this runs the
/// real offload path against a scripted `adb` stand-in (the hook the offload code already provides).
final class OffloadDateFoldersTests: XCTestCase {

    func testClipsAreFiledByShootingDayAndUndatedFilesKeepTheirPath() throws {
        let sandbox = try makeSandbox()
        let fixture = sandbox.appendingPathComponent("phone")
        let destination = sandbox.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)

        // Two clips on different days, one file whose name carries no date.
        let names = ["260622_143012_VIDEO_23mm.mcraw",
                     "261121_152221_VIDEO_117mm.mcraw",
                     "VIDEO_23mm.mcraw"]
        var files: [AndroidOffload.RemoteFile] = []
        for (index, name) in names.enumerated() {
            let bytes = Data(repeating: UInt8(index + 1), count: 64 + index)
            try bytes.write(to: fixture.appendingPathComponent(name))
            files.append(AndroidOffload.RemoteFile(
                path: "/sdcard/DCIM/MotionCam/\(name)", size: Int64(bytes.count), mtime: 0))
        }

        let adb = try writeFakeADB(in: sandbox, fixture: fixture)
        setenv("MCVAULT_ADB", adb.path, 1)
        defer { unsetenv("MCVAULT_ADB") }

        let report = AndroidOffload.transfer(files, source: "/sdcard/DCIM", to: destination,
                                            mode: .copy, verifyHash: false)

        XCTAssertEqual(report.failed, 0, "messages: \(report.messages)")
        XCTAssertEqual(report.copied, 3)

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: destination
            .appendingPathComponent("20260622/260622_143012_VIDEO_23mm.mcraw").path),
            "a dated clip belongs in its own day folder")
        XCTAssertTrue(fm.fileExists(atPath: destination
            .appendingPathComponent("20261121/261121_152221_VIDEO_117mm.mcraw").path))
        XCTAssertTrue(fm.fileExists(atPath: destination
            .appendingPathComponent("MotionCam/VIDEO_23mm.mcraw").path),
            "a file with no date keeps the phone's own folder rather than being guessed at")
        XCTAssertFalse(fm.fileExists(atPath: destination
            .appendingPathComponent("20260221").path),
            "no folder may be created for a name that carries no date")
    }

    func testAnExistingProjectFolderForThatDayIsUsed() throws {
        let sandbox = try makeSandbox()
        let fixture = sandbox.appendingPathComponent("phone")
        let destination = sandbox.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
        // The library was already organised by hand: the day's project folder exists.
        try FileManager.default.createDirectory(
            at: destination.appendingPathComponent("20260221 - Immersive Experience"),
            withIntermediateDirectories: true)

        let name = "260221_164314_VIDEO_117mm.mcraw"
        let bytes = Data(repeating: 7, count: 100)
        try bytes.write(to: fixture.appendingPathComponent(name))
        let file = AndroidOffload.RemoteFile(path: "/sdcard/DCIM/MotionCam/\(name)",
                                             size: Int64(bytes.count), mtime: 0)

        let adb = try writeFakeADB(in: sandbox, fixture: fixture)
        setenv("MCVAULT_ADB", adb.path, 1)
        defer { unsetenv("MCVAULT_ADB") }

        let report = AndroidOffload.transfer([file], source: "/sdcard/DCIM", to: destination,
                                            mode: .copy, verifyHash: false)
        XCTAssertEqual(report.copied, 1, "messages: \(report.messages)")

        let fm = FileManager.default
        XCTAssertTrue(fm.fileExists(atPath: destination
            .appendingPathComponent("20260221 - Immersive Experience/\(name)").path))
        XCTAssertFalse(fm.fileExists(atPath: destination.appendingPathComponent("20260221").path),
                       "a second folder beside the project would split the day")
    }

    // MARK: helpers

    private func makeSandbox() throws -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("offloaddate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// `adb pull <remote> <local>` copies from a flat fixture directory; anything else fails, which
    /// keeps the test honest about which commands the offload path actually runs.
    private func writeFakeADB(in sandbox: URL, fixture: URL) throws -> URL {
        let script = sandbox.appendingPathComponent("adb")
        let body = """
        #!/bin/sh
        if [ "$1" = "pull" ]; then
          cp "\(fixture.path)/$(basename "$2")" "$3"
          exit $?
        fi
        echo "unsupported: $*" >&2
        exit 1
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        return script
    }
}
