// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "YishanChannelsApp",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(name: "SphCore", targets: ["SphCore"]),
        .executable(name: "YishanChannelsApp", targets: ["YishanChannelsApp"]),
    ],
    targets: [
        .target(
            name: "SphCore",
            path: "Sources/SphCore"
        ),
        .executableTarget(
            name: "YishanChannelsApp",
            dependencies: ["SphCore"],
            path: "Sources/YishanChannelsApp"
        ),
        .executableTarget(
            name: "SphCoreTestRunner",
            dependencies: ["SphCore"],
            path: "Tests/SphCoreTests"
        ),
    ]
)
