import AppKit
import ApplicationServices
import CoreGraphics

/// Permission probes that never spam system dialogs.
/// Accessibility is OPTIONAL for hotkeys (Carbon works without it).
/// We never auto-prompt Accessibility — only open Settings when the user asks.
@MainActor
final class PermissionsManager: ObservableObject {
    static let shared = PermissionsManager()

    @Published private(set) var accessibilityGranted = false
    @Published private(set) var inputMonitoringGranted = false
    @Published private(set) var screenRecordingGranted = false
    /// True when global shortcuts are usable (Carbon registered). Independent of AX trust.
    @Published private(set) var hotkeysOperational = false
    @Published private(set) var lastError: String?

    private var didRequestScreenRecordingThisSession = false
    private var didRequestInputMonitoringThisSession = false
    /// Hard lock: never call AXIsProcessTrustedWithOptions(prompt:true) unless user taps a button.
    private var userInitiatedAccessibilityPrompt = false

    private let workedKey = "screenCaptureWorkedOnce"

    private init() {}

    /// Safe to call often — never shows a dialog.
    func refresh() {
        // prompt:false — never pop the system Accessibility alert
        accessibilityGranted = AXIsProcessTrusted()
        inputMonitoringGranted = Self.preflightListenEvent()
        let preflight = Self.preflightScreenCapture()
        let workedBefore = UserDefaults.standard.bool(forKey: workedKey)
        screenRecordingGranted = preflight || workedBefore
        hotkeysOperational = HotkeyManager.shared.carbonHotkeysRegistered
    }

    func markScreenCaptureWorked() {
        UserDefaults.standard.set(true, forKey: workedKey)
        screenRecordingGranted = true
        lastError = nil
    }

    func markHotkeysOperational(_ ok: Bool) {
        hotkeysOperational = ok
    }

    /// User-initiated only. Opens Settings; optional single system prompt if user opts in.
    func requestAccessibility(showSystemPrompt: Bool = false) {
        accessibilityGranted = AXIsProcessTrusted()
        if accessibilityGranted { return }

        // Always offer Settings — never loop prompts
        openAccessibilitySettings()

        guard showSystemPrompt, !userInitiatedAccessibilityPrompt else { return }
        userInitiatedAccessibilityPrompt = true
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityGranted = AXIsProcessTrustedWithOptions(opts)
    }

    /// User-initiated Input Monitoring request (once per session max).
    @discardableResult
    func requestInputMonitoring() -> Bool {
        inputMonitoringGranted = Self.preflightListenEvent()
        guard !inputMonitoringGranted else { return true }
        openInputMonitoringSettings()
        guard !didRequestInputMonitoringThisSession else { return false }
        didRequestInputMonitoringThisSession = true
        let ok = Self.requestListenEvent()
        inputMonitoringGranted = Self.preflightListenEvent()
        return ok || inputMonitoringGranted
    }

    func requestScreenRecording() async {
        refresh()
        guard !Self.preflightScreenCapture() else {
            screenRecordingGranted = true
            return
        }
        guard !didRequestScreenRecordingThisSession else { return }
        didRequestScreenRecordingThisSession = true
        _ = Self.requestScreenCapture()
        try? await Task.sleep(nanoseconds: 300_000_000)
        refresh()
    }

    func openAccessibilitySettings() { openPrivacyPane("Privacy_Accessibility") }
    func openInputMonitoringSettings() { openPrivacyPane("Privacy_ListenEvent") }
    func openScreenRecordingSettings() { openPrivacyPane("Privacy_ScreenCapture") }
    func openMicrophoneSettings() { openPrivacyPane("Privacy_Microphone") }

    private func openPrivacyPane(_ anchor: String) {
        let candidates = [
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?\(anchor)",
            "x-apple.systempreferences:com.apple.preference.security?\(anchor)"
        ]
        for s in candidates {
            if let url = URL(string: s) {
                NSWorkspace.shared.open(url)
                return
            }
        }
    }

    nonisolated static func preflightScreenCapture() -> Bool {
        if #available(macOS 11.0, *) { return CGPreflightScreenCaptureAccess() }
        return true
    }

    @discardableResult
    nonisolated static func requestScreenCapture() -> Bool {
        if #available(macOS 11.0, *) { return CGRequestScreenCaptureAccess() }
        return false
    }

    nonisolated static func preflightListenEvent() -> Bool {
        if #available(macOS 10.15, *) { return CGPreflightListenEventAccess() }
        return false // do not call AXIsProcessTrusted as fallback (avoids coupling to AX denial)
    }

    nonisolated static func requestListenEvent() -> Bool {
        if #available(macOS 10.15, *) { return CGRequestListenEventAccess() }
        return false
    }

    /// Screen recording is required; Accessibility is optional when Carbon hotkeys work.
    var allCriticalGranted: Bool {
        screenRecordingGranted
    }
}
