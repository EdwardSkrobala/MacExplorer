// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Explorer",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ExplorerCore", targets: ["ExplorerCore"]),
        .executable(name: "Explorer", targets: ["ExplorerApp"]),
        .executable(name: "axdrive", targets: ["axdrive"]),
    ],
    targets: [
        .target(name: "ExplorerCore"),
        .executableTarget(name: "ExplorerApp", dependencies: ["ExplorerCore"]),
        .executableTarget(name: "axdrive"),
        .testTarget(name: "ExplorerCoreTests", dependencies: ["ExplorerCore"]),
        .testTarget(name: "ExplorerAppTests", dependencies: ["ExplorerApp", "ExplorerCore"]),
    ],
    swiftLanguageModes: [.v6]
)
