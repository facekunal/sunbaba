// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Sunbaba",
    platforms: [
        // macOS 14 (Sonoma) or later. See README for why.
        .macOS(.v14)
    ],
    dependencies: [
        // On-device speech recognition (Whisper on Core ML).
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", .upToNextMinor(from: "1.1.1"))
    ],
    targets: [
        .executableTarget(
            name: "Sunbaba",
            dependencies: [
                .product(name: "WhisperKit", package: "WhisperKit")
            ],
            path: "Sources/Sunbaba"
        ),
        // Run with scripts/test.sh.
        .testTarget(
            name: "SunbabaTests",
            dependencies: ["Sunbaba"],
            path: "Tests/SunbabaTests"
        )
    ]
)
