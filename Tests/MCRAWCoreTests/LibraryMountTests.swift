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

    func testAnotherLibrarysServerOnTheSameDriveCounts() {
        let pattern = LibraryMount.serverPattern(list: URL(fileURLWithPath: "/mine/clips.txt"), root: URL(fileURLWithPath: "/home/MCVault"))
        func found(_ command: String) -> Bool { command.range(of: pattern, options: .regularExpression) != nil }
        XCTAssertTrue(found("/x/mcraw4vulkan dng library --list /mine/clips.txt --mountpoint /elsewhere"))
        XCTAssertTrue(found("/x/mcraw4vulkan dng library --list /other/clips.txt --mountpoint /home/MCVault --nfs"))
        XCTAssertTrue(found("/x/mcraw4vulkan dng library --list /other/clips.txt --mountpoint /home/MCVault"))
        XCTAssertFalse(found("/x/mcraw4vulkan dng library --list /other/clips.txt --mountpoint /home/MCVault2 --nfs"))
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

    /// Starting a server ends the last one of its name, so a test drive must not share the user's.
    func testADriveInAnotherPlaceHasItsOwnServer() {
        let usual = LibraryMount.label(for: MountRegistry.defaultRoot())
        let one = LibraryMount.label(for: URL(fileURLWithPath: "/tmp/one")), two = LibraryMount.label(for: URL(fileURLWithPath: "/tmp/two"))
        XCTAssertEqual(usual, "co.nocturnalsun.mcvault.dng-drive")
        XCTAssertEqual(Set([usual, one, two]).count, 3)
    }

    func testMountsGoToTheNewPlaceUnlessTheOldOneIsStillInUse() {
        let new = URL(fileURLWithPath: "/Users/x/MCVault")
        func place(_ table: String) -> String { MountRegistry.root(default: new, before: root, table: { table }).path }
        XCTAssertEqual(place("/dev/disk1 on / (apfs)"), new.path)
        XCTAssertEqual(place("macfuse://A on /Users/x/mcraw4vulkan (macfuse)"), root.path)
        XCTAssertEqual(place("macfuse://A on /Users/x/mcraw4vulkan/260101_VIDEO__abc123 (macfuse)"), root.path)
        XCTAssertEqual(place("macfuse://A on /Users/x/mcraw4vulkan/260101_VIDEO__abc123 (macfuse)\nmacfuse://B on /Users/x/MCVault (macfuse)"), new.path)
    }

    func testOldPathsLeadToTheNewPlaceAndNothingElseIsTouched() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("mcvault-links-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: dir) }
        let old = dir.appendingPathComponent("old"), new = dir.appendingPathComponent("new")
        for name in ["new/A__1", "new/B__2", "old/B__2", "old/exported_proxies"] {
            try fm.createDirectory(at: dir.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try Data("frame".utf8).write(to: new.appendingPathComponent("A__1/A_000000.dng"))
        let served = ["A__1", "B__2"].map(new.appendingPathComponent)
        for _ in 0..<2 { LibraryMount.link(served, in: old, to: new) }
        XCTAssertEqual(try String(contentsOf: old.appendingPathComponent("A__1/A_000000.dng"), encoding: .utf8), "frame")
        XCTAssertNil(try? fm.destinationOfSymbolicLink(atPath: old.appendingPathComponent("B__2").path), "a real folder stays")
        LibraryMount.link([], in: old, to: new)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: old.path).sorted(), ["B__2", "exported_proxies"])
        XCTAssertTrue(fm.fileExists(atPath: new.appendingPathComponent("A__1/A_000000.dng").path), "only the link went")
    }

    func testTheMountTableIsReadWithoutTheMountTool() {
        let table = MountRegistry.mountTable()
        XCTAssertTrue(LibraryMount.isMounted(in: table, root: URL(fileURLWithPath: "/")), table)
    }

    // MARK: - macOS asking about network volumes

    private let asking = "clips added: 2, removed: 0\n", gaveUp = "clips added: 2, removed: 0\nDNG mount cleanup pending: x\n"
    private let ready = "clips added: 2, removed: 0\nDNG library mounted: /x\n"

    private func wait(limit: TimeInterval = 2, log: @escaping () -> String?, served: @escaping () -> Bool = { true },
                      list: @escaping () -> String = { "" }, remove: @escaping () -> Void = {},
                      restart: @escaping () throws -> Void = {}) -> (told: Int, error: String?) {
        var told = 0
        do {
            try LibraryMount.waitUntilReady(noticeAfter: 0.05, limit: limit, step: 0.01, log: log, isServed: served,
                                            list: list, remove: remove, restart: restart) { told += 1 }
            return (told, nil)
        } catch { return (told, "\(error)") }
    }

    func testAReadyDriveSaysNothing() {
        XCTAssertEqual(wait(log: { self.ready }).told, 0)
        XCTAssertNil(wait(log: { nil }).error)
    }

    /// The server that needs no macFUSE ends when macOS refuses it. Starting it again would only ask for the same.
    func testARefusedServerThatEndedSaysWhatToDo() {
        var restarts = 0
        let end = wait(log: { "starting\nError: macOS does not allow reading the DNG mount" }, served: { false }, restart: { restarts += 1 })
        XCTAssertEqual(end.error, LibraryMount.refusedMessage)
        XCTAssertEqual(restarts, 0)
    }

    /// `isServed`, and versions before this one, find the server by how its command begins.
    func testTheNewMountKeepsTheCommandOthersLookFor() {
        let root = URL(fileURLWithPath: "/Users/x/MCVault")
        let old = LibraryMount.command(engine: "/e", root: root, nfs: false), new = LibraryMount.command(engine: "/e", root: root, nfs: true)
        XCTAssertEqual(new, old + ["--nfs"])
        XCTAssertTrue(old.joined(separator: " ").contains("dng library --list \(LibraryMount.listFile.path)"))
        XCTAssertTrue(LibraryMount.isMounted(in: "</tmp/x/dng>:/mcraw4vulkan on /Users/x/MCVault (nfs)", root: root))
    }

    func testAnAnswerInTimeCarriesOn() {
        let began = Date()
        let end = wait(log: { Date().timeIntervalSince(began) > 0.3 ? self.ready : self.asking })
        XCTAssertNil(end.error)
        XCTAssertEqual(end.told, 1)
    }

    /// The server gave up before the answer, then ended: a new one is started and the mount goes on.
    func testALateAnswerStartsTheServerAgain() {
        let began = Date()
        var restarts = 0
        let end = wait(log: { restarts > 0 ? self.ready : self.gaveUp },
                       served: { Date().timeIntervalSince(began) < 0.3 }, restart: { restarts += 1 })
        XCTAssertNil(end.error)
        XCTAssertEqual(restarts, 1)
        XCTAssertEqual(end.told, 1)
    }

    func testARefusalSaysWhereToChangeItAndTakesTheDriveAway() {
        var removed = false
        let end = wait(log: { self.gaveUp }, list: { "ls: /x: Operation not permitted" }, remove: { removed = true })
        XCTAssertTrue(removed)
        XCTAssertTrue(end.error?.contains("Network Volumes") == true, end.error ?? "")
    }

    func testNoAnswerEndsAndAServerThatKeepsEndingIsNotStartedForever() {
        XCTAssertTrue(wait(limit: 0.2, log: { self.asking }).error?.contains("still waiting") == true)
        var restarts = 0
        XCTAssertTrue(wait(log: { "Error: boom\n" }, served: { false }, restart: { restarts += 1 }).error?.contains("boom") == true)
        XCTAssertEqual(restarts, 2)
    }
}
