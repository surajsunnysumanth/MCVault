import XCTest
@testable import MCRAWCore

final class DrivePermissionTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("mcvault-drives-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    func testNoDriveIsNotTheSameAsAllowed() {
        XCTAssertEqual(DrivePermission.ask([]), .none)
        XCTAssertEqual(DrivePermission.ask([dir]), .allowed(1))
    }

    func testADriveUnpluggedMeanwhileIsNotCalledARefusal() {
        let gone = dir.appendingPathComponent("gone")
        XCTAssertEqual(DrivePermission.ask([gone]), .none)
        XCTAssertEqual(DrivePermission.ask([gone, dir]), .allowed(1))
    }
}
