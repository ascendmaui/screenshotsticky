import AppKit
import ScreenCaptureKit

/// Shared helpers to fetch shareable content.
enum ScreenCaptureContent {
    /// Single attempt — do not loop variants (each can re-fire the TCC dialog when denied).
    static func fetch() async throws -> SCShareableContent {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            if content.displays.isEmpty {
                throw CaptureError.noDisplay
            }
            return content
        } catch {
            let ns = error as NSError
            AppDelegate.writeLog("SCShareableContent failed domain=\(ns.domain) code=\(ns.code) \(error.localizedDescription)")
            // -3801 = user declined / not authorized for screen capture
            if ns.domain == "com.apple.ScreenCaptureKit.SCStreamErrorDomain", ns.code == -3801 {
                throw CaptureError.permissionDenied
            }
            throw error
        }
    }

    static func preferredDisplay(in content: SCShareableContent) -> SCDisplay? {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }),
           let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            let id = CGDirectDisplayID(num.uint32Value)
            if let match = content.displays.first(where: { $0.displayID == id }) {
                return match
            }
        }
        return content.displays.first
    }
}
