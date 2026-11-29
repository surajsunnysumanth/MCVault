import XCTest
@testable import MCRAWCore

/// The location pane is only useful if it mirrors the drive. These pin the two ways it can lie:
/// collapsing depth into a flat list, and showing a count that ignores everything underneath.
final class LocationTreeTests: XCTestCase {

    private let paths = [
        "/Volumes/ARCHIVE/20260628 - Shoot/260627_224853_VIDEO_23mm.mcraw",
        "/Volumes/ARCHIVE/20260628 - Shoot/nested/260627_224916_VIDEO_23mm.mcraw",
        "/Volumes/ARCHIVE/20260628 - Shoot/nested/deeper/260627_225717_VIDEO_23mm.mcraw",
        "/Volumes/ARCHIVE/Other/260701_101010_VIDEO_23mm.mcraw",
    ]

    func testIntermediateDirectoriesExistEvenWithoutClips() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "ARCHIVE", count: paths.count))

        XCTAssertNotNil(tree.index["/Volumes/ARCHIVE"])
        XCTAssertNotNil(tree.index["/Volumes/ARCHIVE/20260628 - Shoot"],
                        "a folder holding only subfolders must still appear")
        XCTAssertNotNil(tree.index["/Volumes/ARCHIVE/20260628 - Shoot/nested/deeper"])
        XCTAssertEqual(tree.roots, ["/Volumes/ARCHIVE"])
    }

    func testSubtotalsRollUpAndDirectCountsStayLocal() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "ARCHIVE", count: paths.count))
        let library = try XCTUnwrap(tree.index["/Volumes/ARCHIVE/20260628 - Shoot"])
        let nested = try XCTUnwrap(tree.index["/Volumes/ARCHIVE/20260628 - Shoot/nested"])
        let deeper = try XCTUnwrap(tree.index["/Volumes/ARCHIVE/20260628 - Shoot/nested/deeper"])

        XCTAssertEqual(library.direct, 1)
        XCTAssertEqual(library.subtotal, 3, "subtotal must include everything below, not just direct")
        XCTAssertEqual(nested.direct, 1)
        XCTAssertEqual(nested.subtotal, 2)
        XCTAssertEqual(deeper.direct, 1)
        XCTAssertEqual(deeper.subtotal, 1)
    }

    func testDepthIsRelativeToVolumeRoot() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "ARCHIVE", count: paths.count))
        XCTAssertEqual(tree.index["/Volumes/ARCHIVE"]?.depth, 0)
        XCTAssertEqual(tree.index["/Volumes/ARCHIVE/Other"]?.depth, 1)
        XCTAssertEqual(tree.index["/Volumes/ARCHIVE/20260628 - Shoot/nested/deeper"]?.depth, 3)
    }

    func testCollapsedSubtreesAreOmittedFromVisibleList() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "ARCHIVE", count: paths.count))

        let collapsed = LocationTree.visible(roots: tree.roots, index: tree.index, expanded: [])
        XCTAssertEqual(collapsed.map(\.name), ["ARCHIVE"])

        let firstLevel = LocationTree.visible(roots: tree.roots, index: tree.index, expanded: ["/Volumes/ARCHIVE"])
        XCTAssertEqual(firstLevel.map(\.name), ["ARCHIVE", "20260628 - Shoot", "Other"])

        let all = LocationTree.visible(
            roots: tree.roots, index: tree.index,
            expanded: Set(tree.index.keys))
        XCTAssertEqual(all.count, tree.index.count)
        // Preorder: a parent is always drawn before its children.
        for (i, node) in all.enumerated() where i > 0 {
            XCTAssertGreaterThanOrEqual(node.depth, 0)
            if node.depth > all[i - 1].depth {
                XCTAssertTrue(all[i - 1].children.contains(node.path),
                              "\(node.name) must follow its own parent")
            }
        }
    }

    func testUnusualVolumePrefixFallsBackToTheFolderItself() throws {
        let tree = LocationTree.build(
            paths: ["/home/someone/clips/a.mcraw"],
            volumes: ["Saga"])
        XCTAssertNotNil(tree.index["/home/someone/clips"], "must not lose the folder when the root is unmatched")
        XCTAssertEqual(tree.index["/home/someone/clips"]?.direct, 1)
    }
}
