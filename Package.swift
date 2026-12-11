// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "NoctiaCore",
    platforms: [.iOS("18.0"), .macOS("15.0")],
    products: [.library(name: "NoctiaCore", targets: ["NoctiaCore"])],
    targets: [
        .target(name: "NoctiaCore", path: "Sources/CloudCore"),
        .testTarget(name: "CloudCoreTests", dependencies: ["NoctiaCore"], path: "Tests/CloudCoreTests"),
    ]
)
