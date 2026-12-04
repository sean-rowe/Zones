// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Zones",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "ZonesCore", targets: ["ZonesCore"]),
    ],
    dependencies: [
        // Auto-update. Everything else in the app itself is system frameworks.
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),

        // The trial clock, license activation and trial reminders, shared
        // with Tack.
        .package(url: "https://github.com/sean-rowe/PinyridgeKit.git", from: "0.1.0"),
    ],
    targets: [
        .target(
            name: "ZonesCore",
            dependencies: [
                .product(name: "Sparkle", package: "Sparkle"),
                .product(name: "PinyridgeLicensing", package: "PinyridgeKit"),
            ],
            path: "Sources/ZonesCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "Zones",
            dependencies: ["ZonesCore"],
            path: "Sources/Zones",
            linkerSettings: [
                .linkedFramework("AppKit"),
            ]
        ),
        .testTarget(
            name: "ZonesTests",
            dependencies: [
                "ZonesCore",
                .product(name: "PinyridgeLicensing", package: "PinyridgeKit"),
            ],
            path: "Tests/ZonesTests",
            resources: [
                .copy("Features"),
            ]
        ),
        .testTarget(
            name: "ZonesE2ETests",
            dependencies: ["ZonesCore"],
            path: "Tests/ZonesE2ETests"
        ),
    ]
)
