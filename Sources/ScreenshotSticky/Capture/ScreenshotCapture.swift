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
        AppSettings.shared.ensureDirectories()
        let dir = AppSettings.shared.screenshotDirectory
        let name = Self.timestampedName(prefix: "Screenshot", ext: "png")
        let url = dir.appendingPathComponent(name)

        var lastError: Error?

        // 1) ScreenCaptureKit (best quality)
        do {
            try await captureWithScreenCaptureKit(to: url)
            if FileManager.default.fileExists(atPath: url.path) {
                PermissionsManager.shared.markScreenCaptureWorked()
                return url
            }
        } catch {
            lastError = error
            AppDelegate.writeLog("SCKit capture failed: \(error)")
        }

        // 2) CGDisplayCreateImage
        do {
            try captureWithCGDisplay(to: url)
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
            try captureWithScreencaptureCLI(to: url)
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

    private func captureWithScreenCaptureKit(to url: URL) async throws {
        let content = try await ScreenCaptureContent.fetch()
        guard let display = ScreenCaptureContent.preferredDisplay(in: content) else {
            throw CaptureError.noDisplay
        }

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let width = max(2, display.width)
        let height = max(2, display.height)
        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.scalesToFit = false
        config.showsCursor = true
        config.capturesAudio = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB

        let image = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: config
        )

        try writePNG(image, to: url)
    }

    private func captureWithCGDisplay(to url: URL) throws {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        let displayID = screen.flatMap { screenDisplayID($0) } ?? CGMainDisplayID()

        guard let cgImage = CGDisplayCreateImage(displayID) else {
            throw CaptureError.permissionDenied
        }
        try writePNG(cgImage, to: url)
    }

    private func captureWithScreencaptureCLI(to url: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        // -x no sound, -t png, full screen to path
        process.arguments = ["-x", "-t", "png", url.path]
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

    static func timestampedName(prefix: String, ext: String) -> String {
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
