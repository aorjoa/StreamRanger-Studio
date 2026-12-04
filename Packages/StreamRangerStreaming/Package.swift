// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StreamRangerStreaming",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "StreamRangerStreaming",
            targets: ["StreamRangerStreaming"]
        )
    ],
    dependencies: [
        .package(path: "../StreamRangerCore")
    ],
    targets: [
        .target(
            name: "StreamRangerStreaming",
            dependencies: [
                "StreamRangerCore"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "StreamRangerStreamingTests",
            dependencies: [
                "StreamRangerStreaming",
                "StreamRangerCore"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
