// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "sst",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "sst", targets: ["sst"])],
    targets: [
        .executableTarget(
            name: "sst",
            path: "Sources/sst",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreMedia"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("CryptoKit"),
            ]
        )
    ]
)
