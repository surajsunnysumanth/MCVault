// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MCVault",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "mcindex", targets: ["mcindex"]),
        .executable(name: "MCVaultApp", targets: ["MCVaultApp"]),
        .library(name: "MCRAWCore", targets: ["MCRAWCore"]),
    ],
    targets: [
        .target(name: "MCRAWCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "mcindex", dependencies: ["MCRAWCore"]),
        .executableTarget(name: "MCVaultApp", dependencies: ["MCRAWCore"]),
        .testTarget(name: "MCRAWCoreTests", dependencies: ["MCRAWCore"]),
    ],
    swiftLanguageModes: [.v5]
)
