import XCTest
@testable import MCRAWCore

/// Filing clips by shooting day is the one thing that decides where a file ends up on disk, so
/// these pin the two ways it can go wrong: inventing a date out of six digits that are not one,
/// and scattering a day across two folders because the library was already organised by hand.
final class DateFolderTests: XCTestCase {

    // MARK: the name → folder rule

    func testSixDigitDatePrefixBecomesAFullDateFolder() {
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "260622_143012_VIDEO_23mm.mcraw"),
                       "20260622")
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "261121_152221_VIDEO_117mm.mcraw"),
                       "20261121")
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "251231_235959_VIDEO_63mm.mcraw"),
                       "20251231")
    }

    func testNamesWithoutASixDigitDateAreLeftAlone() {
        for name in [
            "VIDEO_262212_23mm.mcraw",   // digits are not first
            "IMG_260622_001.mcraw",
            "26062_143012_VIDEO.mcraw",  // five digits
            "2606220_143012_VIDEO.mcraw", // seven digits — prefix is still six, see below
            "clip.mcraw",
            ".hidden_260622.mcraw",
        ] {
            // "2606220…" has a valid six-digit prefix, so it is expected to match; every other
            // name here has to be refused.
            let got = DateFolderOrganiser.folderName(forFileName: name)
            if name.hasPrefix("2606220") {
                XCTAssertEqual(got, "20260622", "a leading six-digit date is still a date")
            } else {
                XCTAssertNil(got, "\(name) must not be filed under a date")
            }
        }
    }

    func testImpossibleDatesAreRefused() {
        // These all start with six digits and none of them is a day.
        for name in ["260230_x.mcraw", "261305_x.mcraw", "123456_x.mcraw", "260000_x.mcraw",
                     "000000_x.mcraw", "269999_x.mcraw"] {
            XCTAssertNil(DateFolderOrganiser.folderName(forFileName: name),
                         "\(name) must not be filed under a date")
        }
    }

    func testLeapDayIsAcceptedInALeapYearOnly() {
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "280229_120000_VIDEO.mcraw"),
                       "20280229")
        XCTAssertNil(DateFolderOrganiser.folderName(forFileName: "270229_120000_VIDEO.mcraw"))
    }

    // MARK: DirectLog's eight-digit stamp

    /// MotionCam's DirectLog names start `yyyyMMdd`, and reading only six digits filed every one of them
    /// loose beside the dated folders — the fault reported after 51 ARRI recordings were moved into the vault.
    func testEightDigitDirectLogStampFindsItsDay() {
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "20260627_201120_1x_awg3_logC3.mov"),
                       "20260627")
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "260627_045609_VIDEO_117mm_Panasonic VLOG_Panasonic-WG.mov"),
                       "20260627", "the six-digit shape still resolves")
    }

    func testAnImpossibleEightDigitStampIsRefused() {
        XCTAssertNil(DateFolderOrganiser.folderName(forFileName: "20261340_120000_x.mov"))
        XCTAssertNil(DateFolderOrganiser.folderName(forFileName: "20260230_120000_x.mov"))
    }

    /// Eight digits that are not a date must not shadow a valid six-digit prefix (`26062214_…`).
    func testEightDigitsThatAreNotADateFallBackToSix() {
        XCTAssertEqual(DateFolderOrganiser.folderName(forFileName: "26062214_120000_VIDEO.mcraw"),
                       "20260622")
    }

    /// The move path's own target, which is what "Move to…" runs in the window.
    func testMoveFilesADirectLogMovieIntoItsDayFolder() {
        let source = URL(fileURLWithPath: "/Volumes/STUDIO/20260628 - Library Bar/20260627_201120_1x_awg3_logC3.mov")
        let target = MoveNaming.filedTarget(for: source,
                                           in: URL(fileURLWithPath: "/Volumes/VAULT/Raw Footage"),
                                           organiseByDate: true, day: nil)
        XCTAssertEqual(target.path,
                       "/Volumes/VAULT/Raw Footage/20260627/20260627_201120_1x_awg3_logC3.mov")
    }

    /// And the repair tool has to see movies as loose clips too, or `file-by-date` cannot fix a mis-filed one.
    func testLooseRepairPlanIncludesDirectLogMovies() throws {
        let root = try scratchFolder(named: [])
        for name in ["20260627_201120_1x_awg3_logC3.mov", "260627_045609_VIDEO_117mm_Panasonic VLOG_Panasonic-WG.mov",
                     "A001C012_260708_R1MM.mov", "260622_143012_VIDEO_23mm.mcraw"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let planned = DateFiler.plan(root: root).map(\.from.lastPathComponent)
        XCTAssertEqual(Set(planned),
                       ["20260627_201120_1x_awg3_logC3.mov",
                        "260627_045609_VIDEO_117mm_Panasonic VLOG_Panasonic-WG.mov",
                        "260622_143012_VIDEO_23mm.mcraw"],
                       "the project render is not a DirectLog recording and must be left alone")
    }

    // MARK: where inside the root

    func testAnExistingFolderForThatDayIsReused() throws {
        let root = try scratchFolder(named: ["20260221 - Immersive Experience", "20260627"])
        var organiser = DateFolderOrganiser(root: root)

        XCTAssertEqual(organiser.relativePath(forFileName: "260221_164314_VIDEO_117mm.mcraw"),
                       "20260221 - Immersive Experience",
                       "a day's project folder must keep collecting that day")
    }

    func testANewDayGetsItsOwnFolder() throws {
        let root = try scratchFolder(named: ["20260221 - Immersive Experience"])
        var organiser = DateFolderOrganiser(root: root)

        XCTAssertEqual(organiser.relativePath(forFileName: "260622_143012_VIDEO_23mm.mcraw"),
                       "20260622")
    }

    func testTwoProjectsSharingADayAreNotGuessedBetween() throws {
        let root = try scratchFolder(named: ["20260622 - Playground", "20260622 - Rooftop"])
        var organiser = DateFolderOrganiser(root: root)

        XCTAssertEqual(organiser.relativePath(forFileName: "260622_143012_VIDEO_23mm.mcraw"),
                       "20260622",
                       "picking one of two projects would file footage into the wrong shoot")
    }

    func testABatchAgreesWithItself() throws {
        let root = try scratchFolder(named: ["20260221 - Immersive Experience"])
        var organiser = DateFolderOrganiser(root: root)

        let first = organiser.relativePath(forFileName: "260221_164314_VIDEO_117mm.mcraw")
        let second = organiser.relativePath(forFileName: "260221_180720_VIDEO_23mm.mcraw")
        XCTAssertEqual(first, second)
        XCTAssertEqual(first, "20260221 - Immersive Experience")
    }

    func testUndatedFilesFallThroughToTheCallersOwnLayout() throws {
        let root = try scratchFolder(named: ["20260221 - Immersive Experience"])
        var organiser = DateFolderOrganiser(root: root)

        XCTAssertNil(organiser.relativePath(forFileName: "VIDEO_23mm.mcraw"))
    }

    func testFilesDoNotCountAsFolders() throws {
        // Every top-level entry in a library is not a folder: a stray *file* whose name happens to
        // start with the date must not be mistaken for that day's project.
        let root = try scratchFolder(named: [])
        try Data().write(to: root.appendingPathComponent("20260622 - Playground"))

        var organiser = DateFolderOrganiser(root: root)
        XCTAssertEqual(organiser.relativePath(forFileName: "260622_143012_VIDEO_23mm.mcraw"),
                       "20260622",
                       "a file is not a folder, so it cannot be the day's destination")
    }

    // MARK: helpers

    private func scratchFolder(named folders: [String]) throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("datefolder-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in folders {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name),
                                                    withIntermediateDirectories: true)
        }
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func isDirectory(_ url: URL) throws -> Bool {
        var isDirectory: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        return isDirectory.boolValue
    }
}
