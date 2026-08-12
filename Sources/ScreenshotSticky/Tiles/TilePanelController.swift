import AppKit
import SwiftUI

/// Always-on-top floating strip on the left edge (controls + tiles).
@MainActor
final class TilePanelController: NSObject {
    static let shared = TilePanelController()

    private var panel: NSPanel?
    private var previewWindow: NSWindow?
    private var imageEditorWindow: NSWindow?
    private var videoEditorWindow: NSWindow?

    /// Wired by AppDelegate after creation.
    var onScreenshot: (() -> Void)?
    var onToggleRecord: (() -> Void)?
    var onRegionShot: (() -> Void)?
    var onRegionRec: (() -> Void)?
    var onSetup: (() -> Void)?

    private override init() {
        super.init()
    }

    func setup() {
        if panel != nil {
            relayout()
            return
        }

        let root = ControlStripView(
            store: TileStore.shared,
            settings: AppSettings.shared,
            recorder: ScreenRecorder.shared,
            perms: PermissionsManager.shared,
            onScreenshot: { [weak self] in self?.onScreenshot?() },
            onToggleRecord: { [weak self] in self?.onToggleRecord?() },
            onRegionShot: { [weak self] in self?.onRegionShot?() },
            onRegionRec: { [weak self] in self?.onRegionRec?() },
            onSingleClick: { [weak self] item in self?.showPreview(item) },
            onDoubleClick: { [weak self] item in self?.openEditor(item) },
            onDismiss: { item in TileStore.shared.remove(item) },
            onClearAll: { TileStore.shared.removeAll() },
            onSetup: { [weak self] in self?.onSetup?() }
        )

        let hosting = NSHostingView(rootView: root)
        let width = AppSettings.shared.tileWidth + 40
        let screen = NSScreen.main?.visibleFrame ?? .init(x: 0, y: 0, width: 1280, height: 800)

        let panel = NSPanel(
            contentRect: NSRect(x: screen.minX + 10, y: screen.maxY - 420, width: width, height: 400),
            styleMask: [.borderless, .nonactivatingPanel, .utilityWindow, .hudWindow],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar // above most windows, below menus
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        // Transparent window; SwiftUI draws frosted glass + black border
        panel.contentView = hosting
        panel.isMovableByWindowBackground = true
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true

        self.panel = panel
        panel.orderFrontRegardless()

        NotificationCenter.default.addObserver(
            forName: .tilesDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.relayout() }
        }
        NotificationCenter.default.addObserver(
            forName: .recordingStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.relayout() }
        }
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.relayout() }
        }

        relayout()
    }

    func relayout() {
        guard let panel else { return }
        let screen = NSScreen.main?.visibleFrame
            ?? NSScreen.screens.first?.visibleFrame
            ?? .init(x: 0, y: 0, width: 1280, height: 800)

        let settings = AppSettings.shared
        let count = TileStore.shared.items.count
        let width = settings.tileWidth + 44

        // Header controls ~200pt + tiles
        let controlsH: CGFloat = 200
        let cardH = settings.tileWidth * 0.65 + 28 + 10
        let tilesH = count == 0 ? 60 : CGFloat(min(count, settings.maxVisibleTiles)) * cardH + 16
        let height = min(controlsH + tilesH, screen.height - 40)

        let frame = NSRect(
            x: screen.minX + 12,
            y: screen.maxY - height - 16,
            width: width,
            height: height
        )
        panel.setFrame(frame, display: true, animate: false)
        panel.orderFrontRegardless()
        // Keep visible even when other apps focus
        panel.level = .statusBar
    }

    func showPreview(_ item: CaptureItem) {
        previewWindow?.close()
        let view = QuickPreviewView(
            item: item,
            onClose: { [weak self] in self?.previewWindow?.close() },
            onEdit: { [weak self] in
                self?.previewWindow?.close()
                self?.openEditor(item)
            }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = item.displayName
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.setContentSize(NSSize(width: 860, height: 560))
        window.center()
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        previewWindow = window
    }

    func openEditor(_ item: CaptureItem) {
        switch item.kind {
        case .screenshot: openImageEditor(item)
        case .video: openVideoEditor(item)
        }
    }

    private func openImageEditor(_ item: CaptureItem) {
        imageEditorWindow?.close()
        let view = ImageEditorView(
            item: item,
            onSave: { [weak self] url in
                TileStore.shared.replaceFile(for: item, with: url)
                self?.imageEditorWindow?.close()
            },
            onCancel: { [weak self] in self?.imageEditorWindow?.close() }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Edit — \(item.displayName)"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 1180, height: 780))
        window.minSize = NSSize(width: 900, height: 600)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        imageEditorWindow = window
    }

    private func openVideoEditor(_ item: CaptureItem) {
        videoEditorWindow?.close()
        let view = VideoEditorView(
            item: item,
            onSave: { [weak self] url in
                TileStore.shared.replaceFile(for: item, with: url)
                self?.videoEditorWindow?.close()
            },
            onCancel: { [weak self] in self?.videoEditorWindow?.close() }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "Video Studio — \(item.displayName)"
        window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
        window.setContentSize(NSSize(width: 1280, height: 860))
        window.minSize = NSSize(width: 960, height: 680)
        window.center()
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        videoEditorWindow = window
    }

    func showSettings() {
        SettingsWindowController.shared.show()
    }
}
