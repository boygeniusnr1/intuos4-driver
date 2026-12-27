// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Intuos4Driver",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "IntuosCore"),
        .executableTarget(name: "Intuos4Driver", dependencies: ["IntuosCore"]),
        .testTarget(name: "IntuosCoreTests", dependencies: ["IntuosCore"]),
    ]
)
