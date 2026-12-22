// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SimlockBar",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "SimlockBarCore", targets: ["SimlockBarCore"]),
        .executable(name: "SimlockBar", targets: ["SimlockBar"]),
    ],
    targets: [
        .target(
            name: "SimlockBarCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
            ]
        ),
        .executableTarget(
            name: "SimlockBar",
            dependencies: ["SimlockBarCore"]
        ),
        .testTarget(
            name: "SimlockBarCoreTests",
            dependencies: ["SimlockBarCore"]
        ),
    ]
)
