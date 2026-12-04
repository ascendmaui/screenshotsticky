import SwiftUI
import AppKit
import Carbon.HIToolbox

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @State private var recordingAction: HotkeyAction?
    @State private var monitor: Any?

    @State private var tab = 0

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
                    Text("About").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 260)
            }

            Group {
                switch tab {
                case 1: shortcutsTab
                case 2: aboutTab
                default: generalTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(22)
        .frame(width: 560, height: 500)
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
            Text("Version 1.2.0 · Notarized Developer ID")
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

    func show() {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let view = SettingsView(settings: AppSettings.shared)
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "ScreenshotSticky Settings"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 580, height: 520))
        window.center()
        window.isReleasedWhenClosed = false
        GlassStyle.applyLightChrome(to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }
}
