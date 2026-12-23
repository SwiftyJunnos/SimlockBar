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
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.11.0"),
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
            dependencies: [
                "SimlockBarCore",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            linkerSettings: [
                // bundle.sh copies Sparkle.framework here.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"]),
            ]
        ),
        .testTarget(
            name: "SimlockBarCoreTests",
            dependencies: ["SimlockBarCore"]
        ),
    ]
)
