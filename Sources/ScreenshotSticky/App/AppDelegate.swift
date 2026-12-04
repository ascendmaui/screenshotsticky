import AppKit
import SwiftUI
import os.log
import Carbon
import ScreenshotStickyCore

private let log = Logger(subsystem: "com.screenshotsticky.app", category: "app")

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem?
    private var isBusy = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Dock + full app presence
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = AppIcons.applicationIcon()

        // Standard macOS menu bar (top) when app is focused
        setupMainMenu()

        // Status item runs on main thread immediately (not delayed in Task)
        setupStatusItem()

        Task { @MainActor in
            AppSettings.shared.ensureDirectories()

            let tiles = TilePanelController.shared
            tiles.onScreenshot = { [weak self] in
                Task { @MainActor in await self?.takeScreenshot() }
            }
            tiles.onToggleRecord = { [weak self] in
                Task { @MainActor in await self?.toggleRecording() }
            }
            tiles.onRegionShot = { [weak self] in
                Task { @MainActor in self?.beginRegionSelect(.screenshot) }
            }
            tiles.onRegionRec = { [weak self] in
                Task { @MainActor in self?.beginRegionSelect(.record) }
            }
            tiles.onSetup = { [weak self] in
                Task { @MainActor in self?.showOnboarding() }
            }
            tiles.setup()
            self.wireHotkeys()

            Self.writeLog("launch ok")

            // NEVER auto-prompt Accessibility / Input Monitoring — that was the "bugging" loop.
            // Carbon hotkeys work without Accessibility. Install them first.
            HotkeyManager.shared.start()
            PermissionsManager.shared.refresh()
            Self.writeLog(
                "perms ax=\(PermissionsManager.shared.accessibilityGranted) screen=\(PermissionsManager.shared.screenRecordingGranted) listen=\(PermissionsManager.shared.inputMonitoringGranted) hotkeys=\(PermissionsManager.shared.hotkeysOperational)"
            )

            self.refreshStatusItem()

            BillingStore.shared.rolloverIfNeeded()
            if BillingStore.shared.isSignedIn {
                Task { await BillingStore.shared.refreshEntitlement() }
            } else {
                ConnectWindowController.shared.show()
            }

            // Only open setup once, and only when screen capture is missing
            if !PermissionsManager.shared.screenRecordingGranted && !AppSettings.shared.didShowOnboarding {
                self.showOnboarding()
            }

            TilePanelController.shared.relayout()
        }

        NotificationCenter.default.addObserver(
            forName: .showSettings,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in TilePanelController.shared.showSettings() }
        }

        NotificationCenter.default.addObserver(
            forName: .recordingStateChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                TilePanelController.shared.relayout()
                self?.refreshStatusItem()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        Task { @MainActor in
            TilePanelController.shared.relayout()
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        Task { @MainActor in
            HotkeyManager.shared.stop()
            if ScreenRecorder.shared.isRecording {
                _ = try? await ScreenRecorder.shared.stop()
            }
        }
    }

    // MARK: - Main menu (top menu bar when app is active)

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "About ScreenshotSticky", action: #selector(showAbout), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",")
        appMenu.addItem(withTitle: "Connect Account…", action: #selector(menuConnectAccount), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide ScreenshotSticky", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit ScreenshotSticky", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Capture menu
        let captureItem = NSMenuItem()
        mainMenu.addItem(captureItem)
        let captureMenu = NSMenu(title: "Capture")
        captureItem.submenu = captureMenu
        let shot = captureMenu.addItem(withTitle: "Take Screenshot", action: #selector(menuScreenshot), keyEquivalent: "s")
        shot.keyEquivalentModifierMask = [.control, .option]
        captureMenu.addItem(withTitle: "Start/Stop Recording", action: #selector(menuToggleRecord), keyEquivalent: "r")
            .keyEquivalentModifierMask = [.control, .option]
        captureMenu.addItem(NSMenuItem.separator())
        captureMenu.addItem(withTitle: "Show Control Strip", action: #selector(menuShowStrip), keyEquivalent: "l")
            .keyEquivalentModifierMask = [.command]

        // Window menu
        let windowItem = NSMenuItem()
        mainMenu.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowItem.submenu = windowMenu
        windowMenu.addItem(withTitle: "Setup & Permissions…", action: #selector(menuOnboarding), keyEquivalent: "")
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        NSApp.windowsMenu = windowMenu

        // Help
        let helpItem = NSMenuItem()
        mainMenu.addItem(helpItem)
        let helpMenu = NSMenu(title: "Help")
        helpItem.submenu = helpMenu
        helpMenu.addItem(withTitle: "ScreenshotSticky Help", action: #selector(menuOnboarding), keyEquivalent: "?")
            .keyEquivalentModifierMask = [.command]
        helpMenu.addItem(NSMenuItem.separator())
        helpMenu.addItem(withTitle: "Star us on GitHub", action: #selector(openGitHubRepo), keyEquivalent: "")

        for item in [appMenu, captureMenu, windowMenu, helpMenu].flatMap(\.items) {
            if item.action == #selector(menuScreenshot)
                || item.action == #selector(menuToggleRecord)
                || item.action == #selector(menuShowStrip)
                || item.action == #selector(menuOnboarding)
                || item.action == #selector(menuSettings)
                || item.action == #selector(menuConnectAccount)
                || item.action == #selector(showAbout)
                || item.action == #selector(openGitHubRepo) {
                item.target = self
            }
        }

        NSApp.mainMenu = mainMenu
    }

    // MARK: - Status item (always-visible top-right menu bar icon)

    @MainActor
    private func setupStatusItem() {
        // Remove old if any
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.isVisible = true
        if let button = item.button {
            button.image = AppIcons.menuBarTemplate()
            button.image?.isTemplate = true
            button.imagePosition = .imageOnly
            button.toolTip = "ScreenshotSticky — click for menu"
            button.setButtonType(.momentaryLight)
        }
        item.menu = buildStatusMenu()
        statusItem = item
        Self.writeLog("status item created visible=\(item.isVisible)")
    }

    @MainActor
    private func buildStatusMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        let shot = NSMenuItem(title: "Take Screenshot", action: #selector(menuScreenshot), keyEquivalent: "")
        shot.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        menu.addItem(shot)

        let recTitle = ScreenRecorder.shared.isRecording ? "Stop Recording" : "Start Recording"
        let rec = NSMenuItem(title: recTitle, action: #selector(menuToggleRecord), keyEquivalent: "")
        rec.image = NSImage(systemSymbolName: ScreenRecorder.shared.isRecording ? "stop.circle" : "record.circle", accessibilityDescription: nil)
        menu.addItem(rec)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Region Screenshot  (A then drag)", action: #selector(menuRegionShot), keyEquivalent: "")
        menu.addItem(withTitle: "Region Record  (S then drag)", action: #selector(menuRegionRec), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Show Control Strip", action: #selector(menuShowStrip), keyEquivalent: "")
        menu.addItem(withTitle: "Toggle Minimize Strip", action: #selector(menuToggleMinimize), keyEquivalent: "m")
        menu.addItem(withTitle: "Setup & Permissions…", action: #selector(menuOnboarding), keyEquivalent: "")
        menu.addItem(withTitle: "Connect Account…", action: #selector(menuConnectAccount), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",")

        menu.addItem(NSMenuItem.separator())
        let shotK = AppSettings.shared.binding(for: .screenshot).displayString
        let holdK = AppSettings.shared.binding(for: .recordHold).displayString
        let toggleK = AppSettings.shared.binding(for: .recordToggle).displayString
        let info = NSMenuItem(title: "\(shotK)  ·  hold \(holdK)  ·  \(toggleK)", action: nil, keyEquivalent: "")
        info.isEnabled = false
        menu.addItem(info)

        let hk = NSMenuItem(title: "Hotkeys: \(HotkeyManager.shared.lastStatusMessage.isEmpty ? "starting…" : HotkeyManager.shared.lastStatusMessage)", action: nil, keyEquivalent: "")
        hk.isEnabled = false
        menu.addItem(hk)

        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Clear All Tiles", action: #selector(menuClearTiles), keyEquivalent: "")
        menu.addItem(withTitle: "Reveal Captures Folder", action: #selector(menuRevealFolder), keyEquivalent: "")
        menu.addItem(withTitle: "Star us on GitHub", action: #selector(openGitHubRepo), keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit ScreenshotSticky", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        for item in menu.items where item.action != #selector(NSApplication.terminate(_:)) && item.action != nil {
            item.target = self
            item.isEnabled = true
        }
        return menu
    }

    @MainActor
    private func refreshStatusItem() {
        guard let statusItem else {
            setupStatusItem()
            return
        }
        statusItem.isVisible = true
        statusItem.menu = buildStatusMenu()
        if let button = statusItem.button {
            if ScreenRecorder.shared.isRecording {
                if let img = NSImage(systemSymbolName: "record.circle.fill", accessibilityDescription: "Recording") {
                    img.isTemplate = true
                    button.image = img
                    button.contentTintColor = .systemRed
                }
            } else {
                button.image = AppIcons.menuBarTemplate()
                button.contentTintColor = nil
            }
        }
    }

    @objc private func menuScreenshot() { Task { @MainActor in await takeScreenshot() } }
    @objc private func menuToggleRecord() { Task { @MainActor in await toggleRecording() } }
    @objc private func menuRegionShot() { Task { @MainActor in beginRegionSelect(.screenshot) } }
    @objc private func menuRegionRec() { Task { @MainActor in beginRegionSelect(.record) } }
    @objc private func menuClearTiles() { Task { @MainActor in TileStore.shared.removeAll() } }
    @objc private func menuSettings() { Task { @MainActor in TilePanelController.shared.showSettings() } }
    @objc private func menuConnectAccount() { Task { @MainActor in ConnectWindowController.shared.show() } }
    @objc private func menuOnboarding() { Task { @MainActor in showOnboarding() } }
    @objc private func menuShowStrip() {
        Task { @MainActor in
            StickyChromeState.shared.expand()
            TilePanelController.shared.relayout(animated: true)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
    @objc private func menuToggleMinimize() {
        Task { @MainActor in StickyChromeState.shared.toggle() }
    }
    @objc private func menuRevealFolder() {
        Task { @MainActor in
            AppSettings.shared.ensureDirectories()
            NSWorkspace.shared.open(AppSettings.shared.screenshotDirectory)
        }
    }

    @objc private func openGitHubRepo() {
        Task { @MainActor in
            if let url = URL(string: "https://github.com/ascendmaui/screenshotsticky") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func showAbout() {
        Task { @MainActor in
            let alert = NSAlert()
            alert.messageText = "ScreenshotSticky"
            let shot = AppSettings.shared.binding(for: .screenshot).displayString
            let toggle = AppSettings.shared.binding(for: .recordToggle).displayString
            let hold = AppSettings.shared.binding(for: .recordHold).displayString
            alert.informativeText = "Fast screenshots & recordings as sticky tiles.\n\nShortcuts:\nA then drag — region screenshot\nS then drag — region record\n\(shot) — full screenshot\n\(toggle) — toggle full record\nHold \(hold) — hold to record\n\nVersion 1.5.0"
            alert.alertStyle = .informational
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Star us on GitHub")
            if alert.runModal() == .alertSecondButtonReturn {
                self.openGitHubRepo()
            }
        }
    }

    @MainActor
    private func showOnboarding() {
        OnboardingWindowController.shared.show(
            onScreenshot: { [weak self] in
                Task { @MainActor in await self?.takeScreenshot() }
            },
            onToggleRecord: { [weak self] in
                Task { @MainActor in await self?.toggleRecording() }
            }
        )
    }

    @MainActor
    private func wireHotkeys() {
        let hk = HotkeyManager.shared
        hk.onScreenshot = { [weak self] in
            Task { @MainActor in await self?.takeScreenshot() }
        }
        hk.onRecordHoldStart = { [weak self] in
            Task { @MainActor in await self?.startRecordingIfNeeded() }
        }
        hk.onRecordHoldStop = { [weak self] in
            Task { @MainActor in await self?.stopRecordingIfNeeded() }
        }
        hk.onRecordToggle = { [weak self] in
            Task { @MainActor in await self?.toggleRecording() }
        }
        hk.onRegionScreenshot = { [weak self] in
            Task { @MainActor in self?.beginRegionSelect(.screenshot) }
        }
        hk.onRegionRecord = { [weak self] in
            Task { @MainActor in self?.beginRegionSelect(.record) }
        }

        let region = RegionSelectionController.shared
        region.onComplete = { [weak self] mode, rect in
            Task { @MainActor in
                await self?.handleRegionComplete(mode: mode, rect: rect)
            }
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
    }

    @objc private func handleGetURLEvent(_ event: NSAppleEventDescriptor, withReplyEvent replyEvent: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: string) else { return }
        Task { @MainActor in
            BillingStore.shared.handleIncomingURL(url)
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        Task { @MainActor in
            for url in urls {
                BillingStore.shared.handleIncomingURL(url)
            }
        }
    }

    @MainActor
    private func requireCaptureSlot(_ kind: CaptureKind) -> Bool {
        BillingStore.shared.rolloverIfNeeded()
        guard BillingStore.shared.canStartCapture(kind) else {
            PaywallWindowController.shared.show(kind: kind)
            return false
        }
        return true
    }

    @MainActor
    private func beginRegionSelect(_ mode: RegionCaptureMode) {
        let kind: CaptureKind = mode == .record ? .video : .screenshot
        guard requireCaptureSlot(kind) else { return }
        guard !RegionSelectionController.shared.isSelecting else { return }
        // Hide sticky strip while selecting so it doesn't sit under the marquee
        RegionSelectionController.shared.begin(mode: mode)
    }

    @MainActor
    private func handleRegionComplete(mode: RegionCaptureMode, rect: CGRect) async {
        switch mode {
        case .screenshot:
            await takeRegionScreenshot(rect)
        case .record:
            await startRegionRecording(rect)
        }
    }

    @MainActor
    private func takeRegionScreenshot(_ rect: CGRect) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try await ScreenshotCapture.shared.captureRegion(rect)
            BillingStore.shared.recordCapture(.screenshot)
            TileStore.shared.addScreenshot(url: url)
            TilePanelController.shared.relayout()
            flashFeedback()
            Self.writeLog("region screenshot ok \(url.lastPathComponent)")
        } catch {
            Self.writeLog("region screenshot fail \(error.localizedDescription)")
            showAlert(title: "Region screenshot failed", message: error.localizedDescription)
        }
    }

    @MainActor
    private func startRegionRecording(_ rect: CGRect) async {
        guard requireCaptureSlot(.video) else { return }
        guard !ScreenRecorder.shared.isRecording else { return }
        do {
            try await ScreenRecorder.shared.start(region: rect)
            refreshStatusItem()
            TilePanelController.shared.relayout()
            Self.writeLog("region record start")
        } catch {
            Self.writeLog("region record fail \(error.localizedDescription)")
            showAlert(title: "Region recording failed", message: error.localizedDescription)
        }
    }

    // MARK: - Capture actions (unchanged behavior)

    @MainActor
    private func takeScreenshot() async {
        guard requireCaptureSlot(.screenshot) else { return }
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do {
            let url = try await ScreenshotCapture.shared.captureFullScreen()
            BillingStore.shared.recordCapture(.screenshot)
            TileStore.shared.addScreenshot(url: url)
            TilePanelController.shared.relayout()
            flashFeedback()
            Self.writeLog("screenshot ok \(url.lastPathComponent)")
            PermissionsManager.shared.refresh()
        } catch {
            Self.writeLog("screenshot fail \(error.localizedDescription)")
            showAlert(title: "Screenshot failed", message: error.localizedDescription)
        }
    }

    @MainActor
    private func startRecordingIfNeeded() async {
        guard requireCaptureSlot(.video) else { return }
        guard !ScreenRecorder.shared.isRecording else { return }
        do {
            try await ScreenRecorder.shared.start()
            refreshStatusItem()
            TilePanelController.shared.relayout()
            Self.writeLog("record start")
        } catch {
            Self.writeLog("record start fail \(error.localizedDescription)")
            showAlert(title: "Could not start recording", message: error.localizedDescription)
        }
    }

    @MainActor
    private func stopRecordingIfNeeded() async {
        guard ScreenRecorder.shared.isRecording else { return }
        do {
            if let url = try await ScreenRecorder.shared.stop() {
                BillingStore.shared.recordCapture(.video)
                TileStore.shared.addVideo(url: url)
                TilePanelController.shared.relayout()
                flashFeedback()
                Self.writeLog("record stop ok \(url.lastPathComponent)")
            }
            refreshStatusItem()
        } catch {
            Self.writeLog("record stop fail \(error.localizedDescription)")
            showAlert(title: "Recording failed", message: error.localizedDescription)
            refreshStatusItem()
        }
    }

    @MainActor
    private func toggleRecording() async {
        if ScreenRecorder.shared.isRecording {
            await stopRecordingIfNeeded()
        } else {
            await startRecordingIfNeeded()
        }
    }

    @MainActor
    private func flashFeedback() {
        if let button = statusItem?.button {
            button.appearsDisabled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                button.appearsDisabled = false
            }
        }
        NSSound(named: "Tink")?.play()
    }

    @MainActor
    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .warning
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Open Screen Recording Settings")
        alert.addButton(withTitle: "Setup…")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if response == .alertSecondButtonReturn {
            HotkeyManager.openScreenRecordingSettings()
        } else if response == .alertThirdButtonReturn {
            showOnboarding()
        }
    }

    static func writeLog(_ line: String) {
        let msg = "\(Date()): \(line)\n"
        log.info("\(line, privacy: .public)")
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/ScreenshotSticky.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        handle.seekToEndOfFile()
        if let data = msg.data(using: .utf8) {
            handle.write(data)
        }
    }
}
