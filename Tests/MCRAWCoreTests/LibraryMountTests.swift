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
}
