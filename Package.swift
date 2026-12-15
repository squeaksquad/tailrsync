// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "tailrsync",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "tailrsync", path: "Sources/tailrsync"),
        .testTarget(name: "tailrsyncTests", dependencies: ["tailrsync"], path: "Tests/tailrsyncTests"),
    ]
)
