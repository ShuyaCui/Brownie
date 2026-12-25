// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Brownie",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "BrownieCore",
            targets: ["BrownieCore"]
        ),
        .executable(
            name: "brownie-hook",
            targets: ["BrownieHook"]
        ),
        .executable(
            name: "Brownie",
            targets: ["BrownieApp"]
        )
    ],
    targets: [
        .target(
            name: "BrownieCore",
            dependencies: [],
            path: "Sources/BrownieCore",
            linkerSettings: [
                .linkedLibrary("sqlite3", .when(platforms: [.macOS]))
            ]
        ),
        .executableTarget(
            name: "BrownieHook",
            dependencies: ["BrownieCore"],
            path: "Sources/BrownieHook"
        ),
        .executableTarget(
            name: "BrownieApp",
            dependencies: ["BrownieCore"],
            path: "Sources/BrownieApp"
        ),
        .testTarget(
            name: "BrownieCoreTests",
            dependencies: ["BrownieCore"],
            path: "Tests/BrownieCoreTests"
        )
    ]
)
