// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "swipespace",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "swipespace", path: "Sources/swipespace")
    ]
)
