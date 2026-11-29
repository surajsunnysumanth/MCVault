import XCTest
@testable import MCRAWCore

/// The location pane is only useful if it mirrors the drive. These pin the two ways it can lie:
/// collapsing depth into a flat list, and showing a count that ignores everything underneath.
final class LocationTreeTests: XCTestCase {

    private let paths = [
        "/Volumes/STUDIO/20260628 - Library Bar/260627_224853_VIDEO_23mm.mcraw",
        "/Volumes/STUDIO/20260628 - Library Bar/nested/260627_224916_VIDEO_23mm.mcraw",
        "/Volumes/STUDIO/20260628 - Library Bar/nested/deeper/260627_225717_VIDEO_23mm.mcraw",
        "/Volumes/STUDIO/Other/260701_101010_VIDEO_23mm.mcraw",
    ]

    func testIntermediateDirectoriesExistEvenWithoutClips() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "STUDIO", count: paths.count))

        XCTAssertNotNil(tree.index["/Volumes/STUDIO"])
        XCTAssertNotNil(tree.index["/Volumes/STUDIO/20260628 - Library Bar"],
                        "a folder holding only subfolders must still appear")
        XCTAssertNotNil(tree.index["/Volumes/STUDIO/20260628 - Library Bar/nested/deeper"])
        XCTAssertEqual(tree.roots, ["/Volumes/STUDIO"])
    }

    func testSubtotalsRollUpAndDirectCountsStayLocal() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "STUDIO", count: paths.count))
        let library = try XCTUnwrap(tree.index["/Volumes/STUDIO/20260628 - Library Bar"])
        let nested = try XCTUnwrap(tree.index["/Volumes/STUDIO/20260628 - Library Bar/nested"])
        let deeper = try XCTUnwrap(tree.index["/Volumes/STUDIO/20260628 - Library Bar/nested/deeper"])

        XCTAssertEqual(library.direct, 1)
        XCTAssertEqual(library.subtotal, 3, "subtotal must include everything below, not just direct")
        XCTAssertEqual(nested.direct, 1)
        XCTAssertEqual(nested.subtotal, 2)
        XCTAssertEqual(deeper.direct, 1)
        XCTAssertEqual(deeper.subtotal, 1)
    }

    func testDepthIsRelativeToVolumeRoot() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "STUDIO", count: paths.count))
        XCTAssertEqual(tree.index["/Volumes/STUDIO"]?.depth, 0)
        XCTAssertEqual(tree.index["/Volumes/STUDIO/Other"]?.depth, 1)
        XCTAssertEqual(tree.index["/Volumes/STUDIO/20260628 - Library Bar/nested/deeper"]?.depth, 3)
    }

    func testCollapsedSubtreesAreOmittedFromVisibleList() throws {
        let tree = LocationTree.build(paths: paths, volumes: Array(repeating: "STUDIO", count: paths.count))

        let collapsed = LocationTree.visible(roots: tree.roots, index: tree.index, expanded: [])
        XCTAssertEqual(collapsed.map(\.name), ["STUDIO"])

        let firstLevel = LocationTree.visible(roots: tree.roots, index: tree.index, expanded: ["/Volumes/STUDIO"])
        XCTAssertEqual(firstLevel.map(\.name), ["STUDIO", "20260628 - Library Bar", "Other"])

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
