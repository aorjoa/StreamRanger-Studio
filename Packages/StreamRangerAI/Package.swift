// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StreamRangerAI",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "StreamRangerAI",
            targets: ["StreamRangerAI"]
        )
    ],
    dependencies: [
        .package(path: "../StreamRangerCore")
    ],
    targets: [
        .target(
            name: "StreamRangerAI",
            dependencies: [
                "StreamRangerCore"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "StreamRangerAITests",
            dependencies: [
                "StreamRangerAI",
                "StreamRangerCore"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
