// swift-tools-version: 6.4
import PackageDescription

// Shared utilities for Sefer Design Co. apps: pacing repeating work to save power, and updating an app from its own checkout.
//   SDCPower:   whether anyone can see the app and whether the device is saving power.
//   SDCUpdate:  what an app links: the version line, the update check, progress and messages.
//   sdc-update: the Mac helper that does the pulling and building, installed once for every app.
// SwiftPM reads a remote package's manifest from the root of the repo, so this file stays here and points into packages/apple.
let package = Package(
    name: "app-utils",
    platforms: [.macOS(.v27), .iOS(.v27)],
    products: [
        .library(name: "SDCPower", targets: ["SDCPower"]),
        .library(name: "SDCUpdate", targets: ["SDCUpdate"]),
        .executable(name: "sdc-update", targets: ["sdc-update"]),
    ],
    dependencies: [
        // Open-ended: brand's version is the date, so `from:` would stop at the end of its year.
        .package(url: "https://github.com/SeferDesign/brand", "2026.12.6"..<"3000.0.0"),
    ],
    targets: [
        .target(name: "SDCPower", path: "packages/apple/Sources/SDCPower"),
        .target(name: "SDCUpdateCore", path: "packages/apple/Sources/SDCUpdateCore"),
        .target(name: "SDCUpdate", dependencies: ["SDCPower", "SDCUpdateCore", .product(name: "SeferBrand", package: "brand"), .product(name: "SeferUI", package: "brand")], path: "packages/apple/Sources/SDCUpdate"),
        .executableTarget(name: "sdc-update", dependencies: ["SDCUpdateCore"], path: "packages/apple/Sources/sdc-update"),
        .testTarget(name: "SDCPowerTests", dependencies: ["SDCPower"], path: "packages/apple/Tests/SDCPowerTests"),
        .testTarget(name: "SDCUpdateTests", dependencies: ["SDCUpdate", "SDCUpdateCore"], path: "packages/apple/Tests/SDCUpdateTests"),
        .testTarget(name: "sdc-updateTests", dependencies: ["sdc-update", "SDCUpdateCore"], path: "packages/apple/Tests/sdc-updateTests"),
    ]
)
