import XCTest
@testable import MCRAWCore

final class LibraryMountTests: XCTestCase {
    private let root = URL(fileURLWithPath: "/Users/x/mcraw4vulkan")

    func testTheDriveIsNotConfusedWithAMountBelowOrBesideIt() {
        let drive = "macfuse://A on /Users/x/mcraw4vulkan (macfuse, nodev, fskit)"
        let single = "macfuse://B on /Users/x/mcraw4vulkan/260101_VIDEO__abc123 (macfuse, nodev)"
        let beside = "macfuse://C on /Users/x/mcraw4vulkan-old (macfuse, nodev)"
        XCTAssertTrue(LibraryMount.isMounted(in: "/dev/disk1 on / (apfs)\n" + drive, root: root))
        XCTAssertFalse(LibraryMount.isMounted(in: single + "\n" + beside, root: root))
        XCTAssertTrue(MountRegistry.parseMountPoints(from: drive, root: root).isEmpty)
    }

    func testAddingKeepsOrderAndReplacesAnotherCopyOfTheSameRecording() {
        let list = LibraryMount.adding(["/B/two.mcraw", "/A/three.mcraw", "/A/three.mcraw"],
                                       to: ["/A/one.mcraw", "/A/two.mcraw"])
        XCTAssertEqual(list, ["/A/one.mcraw", "/B/two.mcraw", "/A/three.mcraw"])
    }

    func testRemovingTakesOnlyThatClip() {
        XCTAssertEqual(LibraryMount.removing(["/A/one.mcraw"], from: ["/A/one.mcraw", "/A/one-b.mcraw"]),
                       ["/A/one-b.mcraw"])
    }

    /// The server must not be the app's child, or Force Quit on the app ends it and leaves a dead drive.
    func testTheServerIsStartedByLaunchd() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("drive-\(UUID().uuidString)")
        setenv("MCVAULT_HOME", home.path, 1)
        defer { unsetenv("MCVAULT_HOME"); try? FileManager.default.removeItem(at: home) }
        try LibraryMount.write([])
        let fake = home.appendingPathComponent("engine.sh")
        try "#!/bin/sh\necho parent $PPID\nsleep 20\n".write(to: fake, atomically: true, encoding: .utf8)
        let label = "co.nocturnalsun.mcvault.test-\(UUID().uuidString)"
        defer { _ = Tool.run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"]) }
        XCTAssertFalse(LibraryMount.isServed())
        try LibraryMount.launch(["/bin/sh", fake.path, "dng", "library", "--list", LibraryMount.listFile.path], label: label)
        let deadline = Date().addingTimeInterval(5)
        var log = ""
        while !log.contains("parent"), Date() < deadline {
            usleep(100_000)
            log = (try? String(contentsOf: LibraryMount.logFile, encoding: .utf8)) ?? ""
        }
        XCTAssertEqual(log, "parent 1\n")
        XCTAssertTrue(LibraryMount.isServed())
    }

    func testTheMountTableIsReadWithoutTheMountTool() {
        let table = MountRegistry.mountTable()
        XCTAssertTrue(LibraryMount.isMounted(in: table, root: URL(fileURLWithPath: "/")), table)
    }
}
