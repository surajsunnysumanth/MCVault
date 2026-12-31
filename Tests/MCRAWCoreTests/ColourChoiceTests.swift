import XCTest
@testable import MCRAWCore

/// The clip's own choice of Standard, a look or a film, and what it remembers of the others.
final class ColourChoiceTests: XCTestCase {
    private let portra = Film(category: "Still Film", stock: "Kodak Portra 400", print: "Kodak Professional Portra Endura")

    private func catalog() throws -> Catalog {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-colour-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try Catalog(url: dir.appendingPathComponent("catalog.db"))
    }

    func testAGradeFromBeforeTheChoiceKeepsItsFilmAndOthersFollowTheLibrary() throws {
        var g = Grade(); g.film = portra; g.finish = .film
        let old = try g.payload().replacingOccurrences(of: #""finish":"film","#, with: "").replacingOccurrences(of: #","finish":"film""#, with: "")
        XCTAssertFalse(old.contains("finish"))
        XCTAssertEqual(try Grade.decode(payload: old).activeFilm?.stock, "Kodak Portra 400")
        let plain = try Grade.decode(payload: #"{"version":2,"exposure":1}"#)
        XCTAssertNil(plain.finish)
        XCTAssertEqual(plain.resolved(library: "abc").lookID, "abc")
        XCTAssertNil(plain.resolved(library: nil).lookID)
        XCTAssertFalse(try Grade().payload().contains("finish"))
        XCTAssertNil(try Grade.decode(payload: #"{"finish":"hologram"}"#).finish)
    }

    func testEachChoiceKeepsItsSettingsWhileAnotherIsOn() throws {
        var g = Grade()
        g.lookID = "abc"; g.lookStrength = 0.6
        g.film = portra; g.film?.push = 1
        g.finish = .standard
        g = try Grade.decode(payload: g.clamped().payload())
        XCTAssertNil(g.activeFilm)
        XCTAssertNil(GradeRender.film(grade: g, colour: nil, size: 9))
        XCTAssertNil(g.resolved(library: "library").lookID)
        g.finish = .film
        XCTAssertEqual(g.activeFilm?.push, 1)
        XCTAssertNil(g.active.lookID)
        g.finish = .look
        XCTAssertEqual(g.resolved(library: "library").lookID, "abc")
        XCTAssertEqual(g.active.lookStrength, 0.6)
        XCTAssertNil(g.active.film)
    }

    func testWhatIsOnlyRememberedDoesNotMakeAClipEdited() {
        var g = Grade()
        g.film = portra; g.lookID = "abc"; g.lookStrength = 0.4; g.finish = .standard
        XCTAssertTrue(g.isDefault)
        XCTAssertFalse(g.followsLibrary)
        g.finish = .film
        XCTAssertFalse(g.isDefault)
        g.finish = .look
        XCTAssertFalse(g.isDefault)
        g.lookID = nil
        XCTAssertTrue(g.isDefault, "a look that was never chosen is the standard one")
        g.finish = .film; g.film = nil
        XCTAssertTrue(g.isDefault, "so is a film")
        XCTAssertTrue(Grade().followsLibrary)
    }

    func testTheCatalogueKeepsWhatAClipRemembersButOnlyBadgesAnEdit() throws {
        let c = try catalog()
        var g = Grade(); g.film = portra; g.finish = .standard
        try c.setGrade(g, fingerprint: "a")
        XCTAssertEqual(try c.grade(fingerprint: "a")?.film?.stock, "Kodak Portra 400")
        XCTAssertEqual(try c.gradedFingerprints(), [])
        g.finish = .film
        try c.setGrade(g, fingerprint: "a")
        XCTAssertEqual(try c.gradedFingerprints(), ["a"])
        try c.setGrade(Grade(), fingerprint: "a")
        XCTAssertNil(try c.grade(fingerprint: "a"))
    }

    func testTheFlatTableChangesNothing() throws {
        let nodes: [Float] = (0 ..< 8).flatMap { i in [Float(i & 1), Float(i >> 1 & 1), Float(i >> 2), 0] }
        let out = CubeFile(size: 2, values: nodes).sample(0.21, 0.77, 0.4)
        for (a, b) in zip(out, [0.21, 0.77, 0.4]) { XCTAssertEqual(a, b, accuracy: 1e-6) }
    }
}
