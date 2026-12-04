// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StreamRangerMedia",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "StreamRangerMedia",
            targets: ["StreamRangerMedia"]
        )
    ],
    dependencies: [
        .package(path: "../StreamRangerCore")
    ],
    targets: [
        .target(
            name: "StreamRangerMedia",
            dependencies: [
                "StreamRangerCore"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "StreamRangerMediaTests",
            dependencies: [
                "StreamRangerMedia",
                "StreamRangerCore"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
