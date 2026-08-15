import SwiftUI
import AppKit

struct OnboardingView: View {
    var onScreenshot: () -> Void
    var onToggleRecord: () -> Void
    var onOpenSettings: () -> Void
    var onDismiss: () -> Void

    @ObservedObject private var perms = PermissionsManager.shared
    @ObservedObject private var recorder = ScreenRecorder.shared
    @State private var statusText = "Checking…"
    @State private var isBusy = false
    @State private var lastAction = ""

    /// Slow, silent status poll — never calls APIs that show system dialogs.
    private let timer = Timer.publish(every: 3.0, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("ScreenshotSticky")
                        .font(.title2.weight(.bold))
                    Text("Click the left-edge buttons — no hotkeys required")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            GroupBox("1. Grant Screen Recording (required)") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Image(systemName: perms.screenRecordingGranted ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(perms.screenRecordingGranted ? .green : .red)
                            .font(.title2)
                        VStack(alignment: .leading) {
                            Text("Screen & System Audio Recording").font(.headline)
                            Text(perms.screenRecordingGranted ? "Granted" : "Not granted — capture will fail")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    Text("Click Open Settings once, turn ON ScreenshotSticky, then Quit & Reopen. Do not click Open Settings repeatedly.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open Screen Recording Settings") {
                            // Settings only — no re-request (avoids dialog spam)
                            perms.openScreenRecordingSettings()
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Quit & Reopen App") { relaunchSelf() }
                    }
                }
                .padding(6)
            }

            GroupBox("2. Shortcuts (usually work without Accessibility)") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: perms.hotkeysOperational ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .foregroundStyle(perms.hotkeysOperational ? .green : .orange)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Keyboard shortcuts").font(.subheadline.weight(.semibold))
                            Text(perms.hotkeysOperational
                                 ? "Active — ⌃⌥ Space / ↑ / ↓"
                                 : "Not registered — open Settings → Reinstall Hotkeys")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    Text("⌃⌥ Space = screenshot · ⌃⌥ ↑ = toggle record · hold ⌃⌥ ↓ = record")
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                    Text("Accessibility is optional. Only enable it if shortcuts fail while another app is focused. We never auto-prompt for it.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button("Open Accessibility Settings (optional)") {
                        perms.openAccessibilitySettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(6)
            }

            GroupBox("3. Test") {
                VStack(spacing: 10) {
                    HStack {
                        Button {
                            isBusy = true
                            lastAction = "Screenshot…"
                            onScreenshot()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                isBusy = false
                                lastAction = "Done — check left edge for a tile"
                            }
                        } label: {
                            Label("Take Screenshot", systemImage: "camera.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(isBusy)

                        Button {
                            lastAction = recorder.isRecording ? "Stopping…" : "Recording…"
                            onToggleRecord()
                        } label: {
                            Label(
                                recorder.isRecording ? "Stop Recording" : "Start Recording",
                                systemImage: recorder.isRecording ? "stop.fill" : "record.circle"
                            )
                            .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .tint(recorder.isRecording ? .red : nil)
                    }
                    if !recorder.lastStatus.isEmpty {
                        Text(recorder.lastStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    if !lastAction.isEmpty {
                        Text(lastAction).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(6)
            }

            Text(statusText)
                .font(.caption)
                .foregroundStyle(perms.screenRecordingGranted ? .green : .orange)

            HStack {
                Button("Refresh") {
                    perms.refresh()
                    updateStatus()
                }
                Button("Settings…") { onOpenSettings() }
                Spacer()
                Button(perms.screenRecordingGranted ? "Done" : "Hide") {
                    AppSettings.shared.didShowOnboarding = true
                    onDismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
        .onAppear {
            // Silent status only — launch path already requested once if needed
            perms.refresh()
            updateStatus()
            HotkeyManager.shared.start()
        }
        .onReceive(timer) { _ in
            // Silent CGPreflight only — never SCShareableContent / never dialogs
            perms.refresh()
            updateStatus()
        }
    }

    private func permLine(ok: Bool, title: String, detail: String, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button(ok ? "Open" : "Open Settings…", action: action).buttonStyle(.bordered)
        }
    }

    private func updateStatus() {
        if perms.screenRecordingGranted {
            statusText = "Screen Recording OK — use the left-edge Screenshot / Record buttons."
        } else {
            statusText = "Screen Recording is OFF. Open settings → enable ScreenshotSticky → Quit & Reopen."
        }
    }

    private func relaunchSelf() {
        let appPath = "/Applications/ScreenshotSticky.app"
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = ["-c", "sleep 0.8; open '\(appPath)'"]
        try? task.run()
        NSApp.terminate(nil)
    }
}

@MainActor
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()
    private var window: NSWindow?

    func show(
        onScreenshot: @escaping () -> Void,
        onToggleRecord: @escaping () -> Void
    ) {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = OnboardingView(
            onScreenshot: onScreenshot,
            onToggleRecord: onToggleRecord,
            onOpenSettings: { SettingsWindowController.shared.show() },
            onDismiss: { [weak self] in self?.window?.close() }
        )
        let hosting = NSHostingController(rootView: view)
        let window = NSWindow(contentViewController: hosting)
        window.title = "ScreenshotSticky Setup"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 540, height: 620))
        window.center()
        window.isReleasedWhenClosed = false
        window.level = .floating
        GlassStyle.applyLightChrome(to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }
}
