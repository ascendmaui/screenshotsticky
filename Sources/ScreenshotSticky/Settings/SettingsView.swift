import SwiftUI
import AppKit
import Carbon.HIToolbox
import ScreenshotStickyCore

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var billing = BillingStore.shared
    @State private var recordingAction: HotkeyAction?
    @State private var monitor: Any?

    @State private var tab: Int
    @State private var keyDraft = ""

    init(settings: AppSettings, initialTab: Int? = nil) {
        self.settings = settings
        let start = initialTab ?? (BillingStore.shared.isSignedIn ? 0 : 2)
        _tab = State(initialValue: start)
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Image(systemName: "pin.fill")
                    .foregroundStyle(GlassStyle.lilac)
                Text("Settings")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(GlassStyle.ink)
                Spacer()
                Picker("", selection: $tab) {
                    Text("General").tag(0)
                    Text("Shortcuts").tag(1)
                    Text("Plan").tag(2)
                    Text("About").tag(3)
                }
                .pickerStyle(.segmented)
                .frame(width: 320)
            }

            Group {
                switch tab {
                case 1: shortcutsTab
                case 2: planTab
                case 3: aboutTab
                default: generalTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(22)
        .frame(width: 580, height: 620)
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
        .onDisappear { stopRecordingHotkey() }
    }

    private var generalTab: some View {
        Form {
            Section("Save Locations") {
                directoryRow(
                    title: "Screenshots",
                    url: settings.screenshotDirectory
                ) { url in
                    settings.screenshotDirectory = url
                    settings.ensureDirectories()
                }
                directoryRow(
                    title: "Recordings",
                    url: settings.videoDirectory
                ) { url in
                    settings.videoDirectory = url
                    settings.ensureDirectories()
                }
            }

            RecordingSourcesSection()

            Section("Sticky Tiles") {
                HStack {
                    Text("Tile width")
                    Slider(value: $settings.tileWidth, in: 100...220, step: 10)
                    Text("\(Int(settings.tileWidth)) px")
                        .monospacedDigit()
                        .frame(width: 50, alignment: .trailing)
                }
                Stepper("Max visible tiles: \(settings.maxVisibleTiles)", value: $settings.maxVisibleTiles, in: 3...20)
            }

            Section("Permissions") {
                HStack {
                    permissionBadge(
                        ok: PermissionsManager.shared.hotkeysOperational,
                        title: "Hotkeys (Carbon)"
                    )
                    Text(PermissionsManager.shared.hotkeysOperational ? "Working" : "Not registered")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                HStack {
                    permissionBadge(
                        ok: PermissionsManager.shared.accessibilityGranted,
                        title: "Accessibility (optional)"
                    )
                    Button("Open Settings…") {
                        // Never system-prompt spam — Settings only
                        PermissionsManager.shared.openAccessibilitySettings()
                    }
                }
                HStack {
                    permissionBadge(
                        ok: PermissionsManager.shared.screenRecordingGranted,
                        title: "Screen Recording"
                    )
                    Button("Open Settings…") {
                        PermissionsManager.shared.openScreenRecordingSettings()
                    }
                }
                Text("Accessibility is optional. Shortcuts use system hotkeys that work without it. Screen Recording is required for capture.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .onAppear {
                PermissionsManager.shared.refresh()
            }
        }
        .formStyle(.grouped)
    }

    private var shortcutsTab: some View {
        Form {
            Section {
                Text("Click “Record”, then press the new shortcut. Defaults use Fn combinations; if Fn is unreliable on your keyboard, Control+Option + the same key also works as a built-in fallback.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Actions") {
                ForEach(HotkeyAction.allCases) { action in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(action.title)
                            Text(action.help)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(settings.binding(for: action).displayString)
                            .font(.system(.body, design: .rounded).weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(Color.secondary.opacity(0.15)))

                        Button(recordingAction == action ? "Listening…" : "Record") {
                            if recordingAction == action {
                                stopRecordingHotkey()
                            } else {
                                startRecordingHotkey(for: action)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }

            Button("Reset to Defaults") {
                settings.resetHotkeys()
                HotkeyManager.shared.reload()
                PermissionsManager.shared.refresh()
            }
            Button("Reinstall Hotkeys Now") {
                HotkeyManager.shared.reload()
                PermissionsManager.shared.refresh()
            }
            Text(HotkeyManager.shared.lastStatusMessage.isEmpty
                 ? "Hotkeys will show status after install."
                 : HotkeyManager.shared.lastStatusMessage)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Shortcuts work via system hotkeys (no Accessibility required).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }

    private var planTab: some View {
        Form {
            Section("Account") {
                LabeledContent("Status", value: billing.isSignedIn ? "Connected" : "Not connected")
                LabeledContent("Signed in", value: signedInLabel)
                LabeledContent("Plan", value: billing.plan.displayName)
                LabeledContent("Access", value: accessLabel)
                if !billing.lastMessage.isEmpty {
                    Text(billing.lastMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if billing.isSignedIn {
                    HStack {
                        Button("Refresh") { Task { await billing.refreshEntitlement() } }
                            .disabled(billing.isBusy)
                        Button("Manage billing") { Task { await billing.openPortal() } }
                        Spacer()
                        Button("Sign out on this Mac") { billing.signOut() }
                    }
                } else {
                    Button("Sign in and connect this Mac…") {
                        billing.openSignIn()
                    }
                    Text("A browser window opens. Sign in there, then allow it to open ScreenshotSticky. This tab updates to Connected.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if !billing.isSignedIn {
                Section("Or paste a Mac app key") {
                    TextField("ss1.… key from the website", text: $keyDraft)
                    HStack {
                        Button("Paste & Connect") {
                            if let token = BillingStore.tokenFromPasteboard() {
                                keyDraft = token
                                billing.applyDeviceToken(token)
                            } else {
                                billing.applyDeviceToken(keyDraft)
                            }
                        }
                        Button("Connect") { billing.applyDeviceToken(keyDraft) }
                    }
                }
            }

            Section("Usage this month") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Screenshots")
                        Spacer()
                        Text(billing.usageLabel(.screenshot)).monospacedDigit()
                    }
                    ProgressView(value: CaptureQuota.fraction(used: billing.screenshotsUsed, limit: billing.plan.monthlyScreenshotLimit))
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Video recordings")
                        Spacer()
                        Text(billing.usageLabel(.video)).monospacedDigit()
                    }
                    ProgressView(value: CaptureQuota.fraction(used: billing.videosUsed, limit: billing.plan.monthlyVideoLimit))
                }
                Text("Limits reset on the 1st of each month. Studios, tiles, and export stay included on every plan.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Upgrade") {
                Button("Hosted · $5/month · 1,000 screenshots · 100 recordings") {
                    Task { await billing.startCheckout(plan: .hosted) }
                }
                Button("Premium · $4.99/month · Unlimited + Pro Tools + priority support") {
                    Task { await billing.startCheckout(plan: .premium) }
                }
                Button("Free & open source · Self-host for $0 (MIT)") {
                    billing.openSelfHost()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            billing.rolloverIfNeeded()
            if billing.isSignedIn {
                Task { await billing.refreshEntitlement() }
            } else {
                billing.beginClipboardWatch()
            }
        }
        .onChange(of: billing.isSignedIn) { _, signedIn in
            if signedIn { tab = 2 }
        }
    }

    private var signedInLabel: String {
        if !billing.isSignedIn { return "Not connected" }
        if !billing.accountName.isEmpty { return billing.accountName }
        if !billing.accountEmail.isEmpty { return billing.accountEmail }
        return "Connected"
    }

    private var accessLabel: String {
        if !billing.isSignedIn { return "Sign in to start" }
        if billing.lifetime || billing.hasPaidAccess { return "Active" }
        if billing.trialActive { return "14-day free trial" }
        return "Free"
    }

    private var aboutTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ScreenshotSticky")
                .font(.title2.weight(.bold))
            Text("Fast screenshots & screen recordings as sticky tiles on the left of your screen.")
                .foregroundStyle(.secondary)
            Divider()
            Group {
                labeled("Screenshot", settings.binding(for: .screenshot).displayString)
                labeled("Hold to record", settings.binding(for: .recordHold).displayString)
                labeled("Toggle record", settings.binding(for: .recordToggle).displayString)
            }
            .font(.body.monospaced())
            Spacer()
            Text("Version 1.6.0 · Notarized Developer ID")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("Uses code from FFmpeg (http://ffmpeg.org), licensed under the LGPLv2.1. See THIRD_PARTY_LICENSES.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
    }

    private func labeled(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }

    private func directoryRow(title: String, url: URL, onPick: @escaping (URL) -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(url.path)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            Button("Choose…") {
                let panel = NSOpenPanel()
                panel.canChooseFiles = false
                panel.canChooseDirectories = true
                panel.canCreateDirectories = true
                panel.directoryURL = url
                if panel.runModal() == .OK, let picked = panel.url {
                    onPick(picked)
                }
            }
            Button("Reveal") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    private func permissionBadge(ok: Bool, title: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(title)
        }
    }

    private func startRecordingHotkey(for action: HotkeyAction) {
        stopRecordingHotkey()
        recordingAction = action
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            let binding = HotkeyBinding.from(event: event)
            // Ignore pure modifier presses
            if event.keyCode == UInt16(kVK_Command) || event.keyCode == UInt16(kVK_Shift)
                || event.keyCode == UInt16(kVK_Option) || event.keyCode == UInt16(kVK_Control)
                || event.keyCode == UInt16(kVK_Function) {
                return event
            }
            settings.hotkeys[action] = binding
            HotkeyManager.shared.reload()
            stopRecordingHotkey()
            return nil
        }
    }

    private func stopRecordingHotkey() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
        }
        monitor = nil
        recordingAction = nil
    }
}

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(planTab: Bool = false) {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = SettingsView(settings: AppSettings.shared, initialTab: planTab ? 2 : nil)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "ScreenshotSticky Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 600, height: 640))
        window.center()
        window.isReleasedWhenClosed = false
        GlassStyle.applyLightChrome(to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }
}
