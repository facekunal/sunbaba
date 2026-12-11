// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Sunbaba",
    platforms: [
        // macOS 14 (Sonoma) or later. See README for why.
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "Sunbaba",
            path: "Sources/Sunbaba"
        )
    ]
)
