// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "VectorScroll",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "VectorScroll",
            path: "Sources/VectorScroll"
        ),
        .testTarget(
            name: "VectorScrollTests",
            dependencies: ["VectorScroll"],
            path: "Tests/VectorScrollTests"
        ),
    ]
)
