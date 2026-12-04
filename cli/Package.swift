// swift-tools-version: 5.9
import Foundation
import PackageDescription

// SwiftPM derives local package identity from the parent directory's basename
// (e.g. "screenshotsticky", "ScreenshotSticky", or a git worktree like "ScreenshotSticky-sst").
let rootPackageIdentity = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .lastPathComponent

let package = Package(
    name: "sst",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "sst", targets: ["sst"]),
        .library(name: "SSTCore", targets: ["SSTCore"]),
    ],
    dependencies: [
        .package(path: ".."),
    ],
    targets: [
        .target(
            name: "SSTCore",
            dependencies: [
                .product(name: "ScreenshotStickyCore", package: rootPackageIdentity),
            ],
            path: "Sources/SSTCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("CryptoKit"),
            ]
        ),
        .executableTarget(
            name: "sst",
            dependencies: ["SSTCore"],
            path: "Sources/sst"
        ),
        .testTarget(
            name: "SSTTests",
            dependencies: [
                "SSTCore",
                .product(name: "ScreenshotStickyCore", package: rootPackageIdentity),
            ],
            path: "Tests/SSTTests"
        ),
    ]
)
