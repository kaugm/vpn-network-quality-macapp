// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "NetQualityBar",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "NetQualityCore"),
        .executableTarget(name: "NetQualityBar", dependencies: ["NetQualityCore"]),
        .executableTarget(name: "SelfTest", dependencies: ["NetQualityCore"]),
    ]
)
