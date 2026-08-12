import AppKit

enum AppIcons {
    /// Template image for the menu-bar status item (always visible, monochrome).
    static func menuBarTemplate(size: CGFloat = 18) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: 1.5, dy: 1.5)
            // Rounded square body
            let body = NSBezierPath(roundedRect: inset.insetBy(dx: 1, dy: 3).offsetBy(dx: 0, dy: -0.5),
                                    xRadius: 2.5, yRadius: 2.5)
            NSColor.black.setStroke()
            body.lineWidth = 1.4
            body.stroke()
            // Lens
            let lensR: CGFloat = size * 0.18
            let c = NSPoint(x: rect.midX, y: rect.midY - 0.5)
            let lens = NSBezierPath(ovalIn: NSRect(x: c.x - lensR, y: c.y - lensR, width: lensR * 2, height: lensR * 2))
            lens.lineWidth = 1.3
            lens.stroke()
            // Shutter bump
            let bump = NSBezierPath(roundedRect: NSRect(x: rect.midX - 3, y: inset.maxY - 4.5, width: 6, height: 2.2),
                                    xRadius: 0.8, yRadius: 0.8)
            bump.fill()
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Load bundle icon for Dock, with a drawn fallback.
    static func applicationIcon() -> NSImage {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        // Fallback: colored camera
        let size: CGFloat = 128
        let img = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let bg = NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 28, yRadius: 28)
            NSColor(calibratedRed: 0.2, green: 0.45, blue: 0.95, alpha: 1).setFill()
            bg.fill()
            NSColor.white.setStroke()
            let body = NSBezierPath(roundedRect: rect.insetBy(dx: 32, dy: 40), xRadius: 8, yRadius: 8)
            body.lineWidth = 6
            body.stroke()
            let lens = NSBezierPath(ovalIn: rect.insetBy(dx: 48, dy: 48))
            lens.lineWidth = 6
            lens.stroke()
            return true
        }
        return img
    }
}
