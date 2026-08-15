import AppKit
import Carbon.HIToolbox
import ScreenshotStickyCore

enum RegionCaptureMode {
    case screenshot
    case record
}

/// Full-screen dimmed overlay: click-drag a box, release to capture.
@MainActor
final class RegionSelectionController: NSObject {
    static let shared = RegionSelectionController()

    var onComplete: ((RegionCaptureMode, CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var windows: [NSWindow] = []
    private var views: [SelectionOverlayView] = []
    private var mode: RegionCaptureMode = .screenshot
    private var isActive = false

    private override init() {
        super.init()
    }

    var isSelecting: Bool { isActive }

    func begin(mode: RegionCaptureMode) {
        guard !isActive else { return }
        // Don't stack on top of an existing recording session for region record
        if mode == .record, ScreenRecorder.shared.isRecording {
            NSSound.beep()
            return
        }
        self.mode = mode
        isActive = true
        showOverlays()
        AppDelegate.writeLog("region select begin mode=\(mode == .screenshot ? "shot" : "rec")")
    }

    func cancel() {
        guard isActive else { return }
        teardown()
        onCancel?()
        AppDelegate.writeLog("region select cancel")
    }

    private func showOverlays() {
        teardownWindowsOnly()
        for screen in NSScreen.screens {
            let view = SelectionOverlayView(frame: screen.frame)
            view.mode = mode
            view.onFinished = { [weak self] globalRect in
                self?.finish(globalRect: globalRect)
            }
            view.onCancel = { [weak self] in
                self?.cancel()
            }

            let win = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            win.isOpaque = false
            win.backgroundColor = .clear
            win.level = .screenSaver
            win.ignoresMouseEvents = false
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            win.hasShadow = false
            win.contentView = view
            win.setFrame(screen.frame, display: true)
            win.makeKeyAndOrderFront(nil)
            windows.append(win)
            views.append(view)
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    private func finish(globalRect: CGRect) {
        guard isActive else { return }
        // Normalize & enforce minimum size (shared pure helper)
        guard let r = RegionGeometry.normalizeSelection(globalRect) else {
            teardown()
            NSSound.beep()
            return
        }
        let m = mode
        teardown()
        onComplete?(m, r)
    }

    private func teardown() {
        isActive = false
        teardownWindowsOnly()
    }

    private func teardownWindowsOnly() {
        for w in windows { w.orderOut(nil) }
        windows.removeAll()
        views.removeAll()
    }
}

// MARK: - Overlay view

final class SelectionOverlayView: NSView {
    var mode: RegionCaptureMode = .screenshot
    var onFinished: ((CGRect) -> Void)?
    var onCancel: (() -> Void)?

    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?
    private var tracking = false

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.makeFirstResponder(self)
    }

    override func draw(_ dirtyRect: NSRect) {
        // Dim full screen
        NSColor.black.withAlphaComponent(0.38).setFill()
        bounds.fill()

        guard let start = startPoint, let current = currentPoint else {
            drawHint()
            return
        }
        let rect = CGRect(
            x: min(start.x, current.x),
            y: min(start.y, current.y),
            width: abs(current.x - start.x),
            height: abs(current.y - start.y)
        )

        // Clear hole for selection (punch through dim)
        NSGraphicsContext.current?.saveGraphicsState()
        let hole = NSBezierPath(rect: bounds)
        hole.append(NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).reversed)
        hole.setClip()
        NSColor.black.withAlphaComponent(0.38).setFill()
        bounds.fill()
        NSGraphicsContext.current?.restoreGraphicsState()

        // Selection glass fill
        NSColor.white.withAlphaComponent(0.06).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()

        // Black border + accent
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 2, yRadius: 2)
        NSColor.black.setStroke()
        border.lineWidth = 2
        border.stroke()

        let accent = NSBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), xRadius: 1, yRadius: 1)
        (mode == .record ? NSColor.systemRed : NSColor.systemBlue).withAlphaComponent(0.9).setStroke()
        accent.lineWidth = 1.5
        accent.stroke()

        // Size label
        let label = "\(Int(rect.width)) × \(Int(rect.height))"
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = (label as NSString).size(withAttributes: attrs)
        let labelOrigin = CGPoint(x: rect.midX - size.width / 2, y: max(8, rect.minY - size.height - 8))
        let bubble = CGRect(x: labelOrigin.x - 8, y: labelOrigin.y - 4, width: size.width + 16, height: size.height + 8)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6).fill()
        NSColor.black.setStroke()
        NSBezierPath(roundedRect: bubble, xRadius: 6, yRadius: 6).stroke()
        (label as NSString).draw(at: labelOrigin, withAttributes: attrs)

        drawHint()
    }

    private func drawHint() {
        let text: String
        switch mode {
        case .screenshot:
            text = "Drag to select · release to screenshot · Esc cancel"
        case .record:
            text = "Drag to select · release to start recording · Esc cancel"
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 13, weight: .medium),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9)
        ]
        let size = (text as NSString).size(withAttributes: attrs)
        let origin = CGPoint(x: bounds.midX - size.width / 2, y: 28)
        let bubble = CGRect(x: origin.x - 14, y: origin.y - 8, width: size.width + 28, height: size.height + 16)
        NSColor.black.withAlphaComponent(0.55).setFill()
        let path = NSBezierPath(roundedRect: bubble, xRadius: 10, yRadius: 10)
        path.fill()
        NSColor.black.setStroke()
        path.lineWidth = 1.25
        path.stroke()
        (text as NSString).draw(at: origin, withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        tracking = true
        startPoint = convert(event.locationInWindow, from: nil)
        currentPoint = startPoint
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard tracking else { return }
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard tracking else { return }
        tracking = false
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
        guard let start = startPoint, let end = currentPoint, let window else {
            onCancel?()
            return
        }
        let local = CGRect(
            x: min(start.x, end.x),
            y: min(start.y, end.y),
            width: abs(end.x - start.x),
            height: abs(end.y - start.y)
        )
        // Convert to global Cocoa screen coords (bottom-left origin)
        let winFrame = window.frame
        // view is flipped; local y is top-left relative
        let globalX = winFrame.origin.x + local.origin.x
        let globalY = winFrame.origin.y + (bounds.height - local.origin.y - local.height)
        let global = CGRect(x: globalX, y: globalY, width: local.width, height: local.height)
        onFinished?(global)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == UInt16(kVK_Escape) {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}
