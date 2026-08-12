import AppKit
import Carbon.HIToolbox
import CoreGraphics

/// Global hotkeys:
/// - Carbon `RegisterEventHotKey` (works app-wide while running; best primary path)
/// - NSEvent global/local monitors (need Accessibility) as backup + hold key-up
/// Debounced so Carbon + monitor never double-fire.
final class HotkeyManager: @unchecked Sendable {
    static let shared = HotkeyManager()

    var onScreenshot: (() -> Void)?
    var onRecordHoldStart: (() -> Void)?
    var onRecordHoldStop: (() -> Void)?
    var onRecordToggle: (() -> Void)?
    /// Hold-free: press A → region screenshot selection. Press S → region record selection.
    var onRegionScreenshot: (() -> Void)?
    var onRegionRecord: (() -> Void)?

    private let lock = NSLock()
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var regionKeyMonitor: Any?
    private var regionKeyLocal: Any?
    private var holdRecordActive = false
    private var lastToggleTime: TimeInterval = 0
    private var lastScreenshotTime: TimeInterval = 0
    private var lastHoldStartTime: TimeInterval = 0

    private var shotBinding = HotkeyBinding.empty
    private var holdBinding = HotkeyBinding.empty
    private var toggleBinding = HotkeyBinding.empty

    private var carbonHandler: EventHandlerRef?
    private var carbonShotRef: EventHotKeyRef?
    private var carbonToggleRef: EventHotKeyRef?
    private var carbonHoldRef: EventHotKeyRef?

    private var didScheduleRetry = false
    private(set) var lastStatusMessage = ""
    /// Carbon global hotkeys do NOT require Accessibility. This is the real "hotkeys work" flag.
    private(set) var carbonHotkeysRegistered = false

    private init() {}

    @MainActor
    func start() {
        stop()
        refreshBindings()

        // Primary path: Carbon (no Accessibility needed)
        installCarbonHotkeys()
        carbonHotkeysRegistered =
            carbonShotRef != nil && carbonToggleRef != nil && carbonHoldRef != nil

        // Always install local monitors (work when app focused). Global if trusted.
        installEventMonitors()
        installRegionKeyMonitors()

        let monOK = globalMonitor != nil || localMonitor != nil
        lastStatusMessage = "carbon=\(carbonHotkeysRegistered) monitors=\(monOK) regionKeys=on"
        AppDelegate.writeLog(
            "hotkeys \(lastStatusMessage) shot=\(shotBinding.displayString) hold=\(holdBinding.displayString) toggle=\(toggleBinding.displayString) A=regionShot S=regionRec"
        )
        PermissionsManager.shared.markHotkeysOperational(carbonHotkeysRegistered)

        // One silent Carbon reinstall if registration failed (conflict / race)
        if !carbonHotkeysRegistered && !didScheduleRetry {
            didScheduleRetry = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                Task { @MainActor in HotkeyManager.shared.start() }
            }
        }
    }

    @MainActor
    func stop() {
        removeCarbonHotkeys()
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let regionKeyMonitor { NSEvent.removeMonitor(regionKeyMonitor) }
        if let regionKeyLocal { NSEvent.removeMonitor(regionKeyLocal) }
        globalMonitor = nil
        localMonitor = nil
        regionKeyMonitor = nil
        regionKeyLocal = nil
        lock.lock()
        holdRecordActive = false
        lock.unlock()
    }

    @MainActor
    func refreshBindings() {
        let s = AppSettings.shared
        lock.lock()
        shotBinding = s.binding(for: .screenshot)
        holdBinding = s.binding(for: .recordHold)
        toggleBinding = s.binding(for: .recordToggle)
        lock.unlock()
    }

    /// Re-read settings and reinstall (call after user changes shortcuts).
    @MainActor
    func reload() {
        start()
    }

    // MARK: - Carbon

    private func installCarbonHotkeys() {
        var eventTypes = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let userData = Unmanaged.passUnretained(self).toOpaque()

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { (_, event, userData) -> OSStatus in
                guard let userData, let event else { return noErr }
                let manager = Unmanaged<HotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                var hotKeyID = EventHotKeyID()
                GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hotKeyID
                )
                let kind = GetEventKind(event)
                if kind == UInt32(kEventHotKeyPressed) {
                    manager.handleCarbonHotKey(id: hotKeyID.id, isDown: true)
                } else if kind == UInt32(kEventHotKeyReleased) {
                    manager.handleCarbonHotKey(id: hotKeyID.id, isDown: false)
                }
                return noErr
            },
            2,
            &eventTypes,
            userData,
            &carbonHandler
        )

        if status != noErr {
            AppDelegate.writeLog("Carbon handler install failed: \(status)")
        }

        lock.lock()
        let shot = shotBinding
        let toggle = toggleBinding
        let hold = holdBinding
        lock.unlock()

        carbonShotRef = registerCarbon(id: 1, binding: shot)
        carbonToggleRef = registerCarbon(id: 2, binding: toggle)
        carbonHoldRef = registerCarbon(id: 3, binding: hold)
    }

    private func registerCarbon(id: UInt32, binding: HotkeyBinding) -> EventHotKeyRef? {
        let carbonMods = carbonModifiers(for: binding)
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: OSType(0x5353544B), id: id) // 'SSTK'
        let err = RegisterEventHotKey(
            UInt32(binding.keyCode),
            carbonMods,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &ref
        )
        if err != noErr {
            AppDelegate.writeLog("RegisterEventHotKey id=\(id) key=\(binding.keyCode) mods=\(carbonMods) err=\(err)")
            return nil
        }
        return ref
    }

    private func carbonModifiers(for binding: HotkeyBinding) -> UInt32 {
        var carbonMods: UInt32 = 0
        let flags = NSEvent.ModifierFlags(rawValue: binding.modifiers)
        if flags.contains(.command) { carbonMods |= UInt32(cmdKey) }
        if flags.contains(.option) { carbonMods |= UInt32(optionKey) }
        if flags.contains(.control) { carbonMods |= UInt32(controlKey) }
        if flags.contains(.shift) { carbonMods |= UInt32(shiftKey) }
        // Carbon requires at least one real modifier for reliable global delivery
        if carbonMods == 0 {
            carbonMods = UInt32(controlKey | optionKey)
        }
        return carbonMods
    }

    private func removeCarbonHotkeys() {
        if let carbonShotRef { UnregisterEventHotKey(carbonShotRef) }
        if let carbonToggleRef { UnregisterEventHotKey(carbonToggleRef) }
        if let carbonHoldRef { UnregisterEventHotKey(carbonHoldRef) }
        carbonShotRef = nil
        carbonToggleRef = nil
        carbonHoldRef = nil
        if let carbonHandler { RemoveEventHandler(carbonHandler) }
        carbonHandler = nil
    }

    private func handleCarbonHotKey(id: UInt32, isDown: Bool) {
        switch id {
        case 1 where isDown:
            fireScreenshot()
        case 2 where isDown:
            fireToggle()
        case 3:
            if isDown { fireHoldStart() } else { fireHoldStop() }
        default:
            break
        }
    }

    // MARK: - NSEvent monitors (backup + hold release)

    private func installEventMonitors() {
        // Always try global — works when Accessibility/Input Monitoring granted
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handleNSEvent(event)
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            self?.handleNSEvent(event)
            return event
        }
        if globalMonitor == nil {
            AppDelegate.writeLog("global key monitor nil (grant Accessibility for background shortcuts)")
        }
    }

    /// A = region screenshot, S = region record (no modifiers, ignore repeats).
    private func installRegionKeyMonitors() {
        let handler: (NSEvent) -> Void = { [weak self] event in
            guard let self else { return }
            guard event.type == .keyDown, !event.isARepeat else { return }
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return }
            // Skip when typing in a text field of our app
            if let first = NSApp.keyWindow?.firstResponder {
                let name = String(describing: type(of: first))
                if name.contains("Text") || name.contains("Field") || name.contains("Editor") {
                    return
                }
            }
            switch Int(event.keyCode) {
            case kVK_ANSI_A:
                DispatchQueue.main.async { self.onRegionScreenshot?() }
            case kVK_ANSI_S:
                DispatchQueue.main.async { self.onRegionRecord?() }
            default:
                break
            }
        }
        regionKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { handler($0) }
        regionKeyLocal = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handler(event)
            // Don't swallow S/A for text — only when no mods; still pass through for typing
            // Actually if we fire region select, still return event so other apps get it
            return event
        }
    }

    private func handleNSEvent(_ event: NSEvent) {
        lock.lock()
        let shot = shotBinding
        let hold = holdBinding
        let toggle = toggleBinding
        lock.unlock()

        if event.type == .keyDown && !event.isARepeat {
            if matches(event, binding: shot) {
                fireScreenshot()
            } else if matches(event, binding: toggle) {
                fireToggle()
            } else if matches(event, binding: hold) {
                fireHoldStart()
            }
        } else if event.type == .keyUp {
            if event.keyCode == hold.keyCode {
                fireHoldStop()
            }
        }
    }

    // MARK: - Debounced fire

    private func fireScreenshot() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard now - lastScreenshotTime > 0.4 else { return }
        lastScreenshotTime = now
        DispatchQueue.main.async { self.onScreenshot?() }
    }

    private func fireToggle() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        defer { lock.unlock() }
        guard now - lastToggleTime > 0.45 else { return }
        lastToggleTime = now
        DispatchQueue.main.async { self.onRecordToggle?() }
    }

    private func fireHoldStart() {
        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let was = holdRecordActive
        if !was {
            holdRecordActive = true
            lastHoldStartTime = now
        }
        lock.unlock()
        if !was {
            DispatchQueue.main.async { self.onRecordHoldStart?() }
        }
    }

    private func fireHoldStop() {
        lock.lock()
        let was = holdRecordActive
        if was { holdRecordActive = false }
        lock.unlock()
        if was {
            DispatchQueue.main.async { self.onRecordHoldStop?() }
        }
    }

    private func matches(_ event: NSEvent, binding: HotkeyBinding) -> Bool {
        guard event.keyCode == binding.keyCode else { return false }
        let device = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let flags = device.intersection([.command, .option, .control, .shift])
        let expected = NSEvent.ModifierFlags(rawValue: binding.modifiers)
            .intersection([.command, .option, .control, .shift])
        if flags == expected { return true }

        // Fallbacks for same key with common modifier pairs
        if flags == [.control, .option] { return true }
        if flags == [.control, .shift] { return true }
        return false
    }

    static func isAccessibilityTrusted(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
