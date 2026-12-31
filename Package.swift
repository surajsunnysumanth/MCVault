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
        .target(name: "MCRAWCore", dependencies: ["CSharedMemory"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "mcindex", dependencies: ["MCRAWCore"]),
        .executableTarget(name: "MCVaultApp", dependencies: ["MCRAWCore"]),
        .target(name: "CSharedMemory"),
        // Runs an OpenFX plug-in outside the app (openfx/ holds the standard's own headers, BSD-3-Clause).
        .executableTarget(name: "mcvault-ofx", cxxSettings: [.headerSearchPath("openfx")],
                          linkerSettings: [.linkedFramework("Metal"), .linkedFramework("Foundation")]),
        .testTarget(name: "MCRAWCoreTests", dependencies: ["MCRAWCore"]),
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx20
)
