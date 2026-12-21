// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "fiio-controller",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "FiioProtocol"),
        .target(name: "FiioHID", dependencies: ["FiioProtocol"]),
        .target(name: "FiioControl", dependencies: ["FiioProtocol", "FiioHID"]),
        .executableTarget(name: "FiioController", dependencies: ["FiioProtocol", "FiioControl"]),
        .testTarget(name: "FiioControlTests", dependencies: ["FiioProtocol", "FiioControl"])
    ]
)
