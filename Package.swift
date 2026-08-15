// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenshotSticky",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ScreenshotSticky", targets: ["ScreenshotSticky"]),
        .library(name: "ScreenshotStickyCore", targets: ["ScreenshotStickyCore"])
    ],
    targets: [
        .target(
            name: "ScreenshotStickyCore",
            path: "Sources/ScreenshotStickyCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics")
            ]
        ),
        .executableTarget(
            name: "ScreenshotSticky",
            dependencies: ["ScreenshotStickyCore"],
            path: "Sources/ScreenshotSticky",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Quartz"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("Carbon")
            ]
        ),
        .testTarget(
            name: "ScreenshotStickyTests",
            dependencies: ["ScreenshotStickyCore"],
            path: "Tests/ScreenshotStickyTests",
            resources: [
                .copy("Fixtures")
            ]
        )
    ]
)
