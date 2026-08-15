import AppKit
import CoreGraphics
import ScreenCaptureKit
import UniformTypeIdentifiers

@MainActor
final class ScreenshotCapture {
    static let shared = ScreenshotCapture()

    private init() {}

    /// Capture the main display (or mouse-containing screen) as a high-quality PNG.
    func captureFullScreen() async throws -> URL {
        try await capture(region: nil)
    }

    /// Capture a global-screen-coordinate region (Cocoa bottom-left origin).
    func captureRegion(_ region: CGRect) async throws -> URL {
        try await capture(region: region.standardized)
    }

    private func capture(region: CGRect?) async throws -> URL {
        AppSettings.shared.ensureDirectories()
        let dir = AppSettings.shared.screenshotDirectory
        let prefix = region == nil ? "Screenshot" : "Screenshot_region"
        let name = Self.timestampedName(prefix: prefix, ext: "png")
        let url = dir.appendingPathComponent(name)

        var lastError: Error?

        // 1) ScreenCaptureKit (best quality)
        do {
            try await captureWithScreenCaptureKit(to: url, region: region)
            if FileManager.default.fileExists(atPath: url.path) {
                PermissionsManager.shared.markScreenCaptureWorked()
                return url
            }
        } catch {
            lastError = error
            AppDelegate.writeLog("SCKit capture failed: \(error)")
        }

        // 2) CGDisplayCreateImage (+ crop)
        do {
            try captureWithCGDisplay(to: url, region: region)
            if FileManager.default.fileExists(atPath: url.path) {
                PermissionsManager.shared.markScreenCaptureWorked()
                return url
            }
        } catch {
            lastError = error
            AppDelegate.writeLog("CGDisplay capture failed: \(error)")
        }

        // 3) Built-in screencapture CLI
        do {
            try captureWithScreencaptureCLI(to: url, region: region)
            if FileManager.default.fileExists(atPath: url.path) {
                PermissionsManager.shared.markScreenCaptureWorked()
                return url
            }
        } catch {
            lastError = error
            AppDelegate.writeLog("screencapture CLI failed: \(error)")
        }

        if let lastError { throw lastError }
        throw CaptureError.captureFailed
    }

    func hasScreenPermission() -> Bool {
        PermissionsManager.preflightScreenCapture()
    }

    private func captureWithScreenCaptureKit(to url: URL, region: CGRect?) async throws {
        let content = try await ScreenCaptureContent.fetch()
        guard let display = ScreenCaptureContent.preferredDisplay(in: content) else {
            throw CaptureError.noDisplay
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let scale = CGFloat(max(filter.pointPixelScale, 1))

        let config = SCStreamConfiguration()
        config.scalesToFit = false
        config.showsCursor = true
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB

        if let region, let source = Self.displayLocalRect(global: region, display: display, scale: scale) {
            config.sourceRect = source
            config.width = max(2, Int(source.width * scale) & ~1)
            config.height = max(2, Int(source.height * scale) & ~1)
        } else {
            config.width = max(2, display.width)
            config.height = max(2, display.height)
        }

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        try writePNG(image, to: url)
    }

    /// Convert global Cocoa rect → display-local points (top-left origin for SC sourceRect).
    static func displayLocalRect(global: CGRect, display: SCDisplay, scale: CGFloat) -> CGRect? {
        // SCDisplay frame is in global top-left points on modern macOS via CGDisplayBounds
        let cgFrame = CGDisplayBounds(display.displayID)
        // Cocoa global is bottom-left; convert global rect to top-left absolute
        let screenH = NSScreen.screens.map(\.frame).reduce(CGFloat(0)) { max($0, $1.maxY) }
        // Prefer display-containing screen
        let displayScreen = NSScreen.screens.first { screen in
            guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDirectDisplayID(num.uint32Value) == display.displayID
        }
        let cocoaDisplayFrame = displayScreen?.frame ?? {
            // Convert CG top-left frame to cocoa bottom-left
            CGRect(
                x: cgFrame.origin.x,
                y: screenH - cgFrame.origin.y - cgFrame.height,
                width: cgFrame.width,
                height: cgFrame.height
            )
        }()

        // Intersection in cocoa space
        let inter = global.intersection(cocoaDisplayFrame)
        guard !inter.isNull, inter.width > 1, inter.height > 1 else { return nil }

        // Local points relative to display origin (top-left for sourceRect)
        let localX = inter.origin.x - cocoaDisplayFrame.origin.x
        let localYFromBottom = inter.origin.y - cocoaDisplayFrame.origin.y
        let localYTopLeft = cocoaDisplayFrame.height - localYFromBottom - inter.height
        return CGRect(x: localX, y: localYTopLeft, width: inter.width, height: inter.height)
    }

    private func captureWithCGDisplay(to url: URL, region: CGRect?) throws {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let displayID = screen.flatMap { screenDisplayID($0) } ?? CGMainDisplayID()

        guard let cgImage = CGDisplayCreateImage(displayID) else {
            throw CaptureError.permissionDenied
        }

        if let region, let screen {
            // Crop in display pixel space
            let scale = screen.backingScaleFactor
            let frame = screen.frame
            let localX = (region.origin.x - frame.origin.x) * scale
            let localYFromBottom = (region.origin.y - frame.origin.y) * scale
            // CGImage origin is top-left
            let localY = CGFloat(cgImage.height) - localYFromBottom - region.height * scale
            let crop = CGRect(
                x: localX,
                y: localY,
                width: region.width * scale,
                height: region.height * scale
            ).integral
            if let cropped = cgImage.cropping(to: crop) {
                try writePNG(cropped, to: url)
                return
            }
        }
        try writePNG(cgImage, to: url)
    }

    private func captureWithScreencaptureCLI(to url: URL, region: CGRect?) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        var args = ["-x", "-t", "png"]
        if let region {
            // screencapture -R x,y,w,h uses top-left global coords
            let mainH = NSScreen.screens.map(\.frame.maxY).max() ?? 0
            let topY = mainH - region.origin.y - region.height
            args += ["-R", "\(Int(region.origin.x)),\(Int(topY)),\(Int(region.width)),\(Int(region.height))"]
        }
        args.append(url.path)
        process.arguments = args
        let err = Pipe()
        process.standardError = err
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else {
            throw CaptureError.permissionDenied
        }
    }

    private func writePNG(_ image: CGImage, to url: URL) throws {
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = NSSize(width: image.width, height: image.height)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw CaptureError.encodeFailed
        }
        try data.write(to: url, options: .atomic)
    }

    private func screenDisplayID(_ screen: NSScreen) -> CGDirectDisplayID? {
        guard let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return nil
        }
        return CGDirectDisplayID(num.uint32Value)
    }

    nonisolated static func timestampedName(prefix: String, ext: String) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss-SSS"
        return "\(prefix)_\(formatter.string(from: Date())).\(ext)"
    }
}

enum CaptureError: LocalizedError {
    case noDisplay
    case captureFailed
    case encodeFailed
    case permissionDenied
    case recordingFailed(String)

    var errorDescription: String? {
        switch self {
        case .noDisplay: return "No display available to capture."
        case .captureFailed: return "Screen capture failed."
        case .encodeFailed: return "Could not encode the capture."
        case .permissionDenied:
            return """
            Screen Recording is blocked for ScreenshotSticky (macOS error -3801).

            1. System Settings → Privacy & Security → Screen & System Audio Recording
            2. Find ScreenshotSticky — turn it OFF, wait 1s, turn it ON
            3. Quit ScreenshotSticky completely
            4. Open it again from /Applications (do not rebuild)

            If it is missing from the list, click Record once to create the entry, then enable it.
            """
        case .recordingFailed(let msg): return "Recording failed: \(msg)"
        }
    }
}
