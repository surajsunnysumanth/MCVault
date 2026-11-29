import XCTest
@testable import MCRAWCore

final class VolumeCatalogTests: XCTestCase {
    func testOfflineIsCatalogueMinusMounted() {
        let known: Set<String> = ["ARCHIVE", "VAULT", "Macintosh HD"]
        let mounted: Set<String> = ["VAULT", "Macintosh HD"]
        XCTAssertEqual(VolumeCatalog.offline(in: known, mounted: mounted), ["ARCHIVE"])
    }

    func testEverythingAttachedLeavesNothingOffline() {
        let known: Set<String> = ["VAULT"]
        XCTAssertTrue(VolumeCatalog.offline(in: known, mounted: ["VAULT"]).isEmpty)
    }

    func testIsOfflineIsTheInverse() {
        XCTAssertTrue(VolumeCatalog.isOffline("ARCHIVE", mounted: ["VAULT"]))
        XCTAssertFalse(VolumeCatalog.isOffline("VAULT", mounted: ["VAULT"]))
    }

    func testCaseAndSpacingAreSignificant() {
        // "VAULT" and "Vault" are different mount names; treating them as equal would hide a missing disk.
        XCTAssertTrue(VolumeCatalog.isOffline("Vault", mounted: ["VAULT"]))
    }

    func testMountScanFindsTheBootVolumeOnThisMachine() {
        // Catches a mount scan that silently returns an empty set, which would mark every volume offline.
        let mounted = VolumeCatalog.mountedNames()
        XCTAssertFalse(mounted.isEmpty, "no volumes detected at all")
        XCTAssertTrue(mounted.contains { !$0.isEmpty })
    }

    func testVolumeRootPointsUnderVolumes() {
        XCTAssertEqual(VolumeCatalog.root(ofVolume: "ARCHIVE").path, "/Volumes/ARCHIVE")
    }
}
