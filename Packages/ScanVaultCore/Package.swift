// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScanVaultCore",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ScanVaultCore",
            targets: ["ScanVaultCore"]
        )
    ],
    targets: [
        .target(
            name: "ScanVaultCore",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
        .testTarget(
            name: "ScanVaultCoreTests",
            dependencies: ["ScanVaultCore"],
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
