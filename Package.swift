// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ScreenshotSticky",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "ScreenshotSticky", targets: ["ScreenshotSticky"])
    ],
    targets: [
        .executableTarget(
            name: "ScreenshotSticky",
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
        )
    ]
)
