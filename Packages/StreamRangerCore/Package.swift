// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "StreamRangerCore",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "StreamRangerCore",
            targets: ["StreamRangerCore"]
        )
    ],
    targets: [
        .target(
            name: "StreamRangerCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "StreamRangerCoreTests",
            dependencies: ["StreamRangerCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
