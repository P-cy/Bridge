// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Bridge",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "BridgeCore", targets: ["BridgeCore"]),
        .executable(name: "bridge", targets: ["bridge"]),
        .executable(name: "BridgeApp", targets: ["BridgeApp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        .target(
            name: "BridgeCore",
            resources: [
                .copy("Resources"),
            ]
        ),
        .target(
            name: "BridgeCLI",
            dependencies: [
                "BridgeCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .executableTarget(name: "bridge", dependencies: ["BridgeCLI"]),
        .executableTarget(name: "BridgeApp", dependencies: ["BridgeCore", "BridgeCLI"]),
        .testTarget(name: "BridgeCoreTests", dependencies: ["BridgeCore"]),
    ]
)
