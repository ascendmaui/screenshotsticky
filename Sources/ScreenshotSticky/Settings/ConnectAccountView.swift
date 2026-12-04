import SwiftUI
import AppKit

struct ConnectAccountView: View {
    @ObservedObject var billing = BillingStore.shared
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "link.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(GlassStyle.lilac)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect this Mac")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                    Text(billing.isSignedIn
                         ? "This Mac is linked to your ScreenshotSticky account."
                         : "Sign in in the browser. We’ll send the key back to this Mac.")
                        .foregroundStyle(GlassStyle.muted)
                }
            }

            if billing.isSignedIn {
                Text("Connected · \(billing.plan.displayName) · \(billing.accountName.isEmpty ? billing.accountEmail : billing.accountName)")
                    .foregroundStyle(.green)
                if !billing.hasPaidAccess && !billing.trialActive {
                    Text("Start your free 14-day trial or subscribe to Hosted ($5/month) on the website.")
                        .foregroundStyle(GlassStyle.muted)
                }
            } else {
                TextEditor(text: $draft)
                    .font(.system(.body, design: .monospaced))
                    .frame(minHeight: 88)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.7)))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.black.opacity(0.08)))
            }

            HStack {
                if billing.isSignedIn {
                    Button("Open Account") {
                        NSWorkspace.shared.open(BillingStore.siteURL.appendingPathComponent("account"))
                    }
                    Button("Sign out on this Mac") { billing.signOut() }
                } else {
                    Button("Sign in and connect…") { billing.openSignIn() }
                    Button("Paste from clipboard") { pasteClipboard() }
                    Button("Connect") {
                        billing.applyDeviceToken(draft.isEmpty ? billing.deviceToken : draft)
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(billing.isBusy)
                }
                Spacer()
            }

            if !billing.lastMessage.isEmpty {
                Text(billing.lastMessage)
                    .font(.callout)
                    .foregroundStyle(GlassStyle.muted)
            }

            Text("Menu bar ScreenshotSticky icon → Connect Account… if you need this window again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 560)
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
        .onAppear {
            if draft.isEmpty { pasteClipboard() }
            if !billing.isSignedIn { billing.beginClipboardWatch() }
        }
    }

    private func pasteClipboard() {
        if let token = BillingStore.tokenFromPasteboard() {
            draft = token
        }
    }
}

@MainActor
final class ConnectWindowController {
    static let shared = ConnectWindowController()
    private var window: NSWindow?

    func show() {
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingController(rootView: ConnectAccountView())
        let window = NSWindow(contentViewController: hosting)
        window.title = "Connect ScreenshotSticky"
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 580, height: 320))
        window.center()
        window.isReleasedWhenClosed = false
        GlassStyle.applyLightChrome(to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }
}
