import SwiftUI
import ScreenshotStickyCore

struct PaywallView: View {
    @ObservedObject var billing = BillingStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar.fill")
                    .foregroundStyle(GlassStyle.lilac)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(GlassStyle.ink)
                    Text(billing.usageSummary)
                        .font(.callout)
                        .foregroundStyle(GlassStyle.muted)
                }
                Spacer()
            }

            usageRow("Screenshots", kind: .screenshot)
            usageRow("Video recordings", kind: .video)

            if !billing.isSignedIn {
                Text("Sign in to start a 14-day unlimited trial. ScreenshotSticky connects automatically when you allow the app to open.")
                    .foregroundStyle(GlassStyle.muted)
                Button("Sign in and connect…") { billing.openSignIn() }
                TextField("Or paste a Mac app key", text: $billing.deviceToken)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { billing.applyDeviceToken(billing.deviceToken) }
                Button("Connect key") { billing.applyDeviceToken(billing.deviceToken) }
            } else {
                Text(billing.trialActive
                     ? "Your unlimited trial is on. Upgrade any time to keep the higher limits after day 14."
                     : "Free includes 75 screenshots and 8 recordings each month. Upgrade for more, or buy Lifetime once.")
                    .foregroundStyle(GlassStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    planButton(.pro)
                    planButton(.unlimited)
                    planButton(.lifetime)
                }
            }

            if !billing.lastMessage.isEmpty {
                Text(billing.lastMessage)
                    .font(.caption)
                    .foregroundStyle(GlassStyle.muted)
            }

            HStack {
                Button("Refresh") { Task { await billing.refreshEntitlement() } }
                    .disabled(billing.isBusy)
                Button("Account") { Task { await billing.openPortal() } }
                Spacer()
                Button("Not now") { PaywallWindowController.shared.close() }
            }
        }
        .padding(22)
        .frame(width: 580)
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
    }

    private var title: String {
        if !billing.isSignedIn { return "Sign in to capture" }
        if billing.trialActive { return "Trial is active" }
        return billing.blockedKind == .video ? "Recording limit reached" : "Screenshot limit reached"
    }

    private func usageRow(_ title: String, kind: CaptureKind) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(billing.usageLabel(kind)).monospacedDigit()
            }
            .font(.callout)
            ProgressView(value: CaptureQuota.fraction(
                used: billing.used(kind),
                limit: kind == .video ? billing.plan.monthlyVideoLimit : billing.plan.monthlyScreenshotLimit
            ))
        }
    }

    private func planButton(_ plan: BillingPlan) -> some View {
        Button {
            Task { await billing.startCheckout(plan: plan) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(plan.displayName).font(.headline)
                Text(plan == .lifetime ? "$\(plan.monthlyPriceUSD) once" : "$\(plan.monthlyPriceUSD)/mo")
                    .font(.subheadline.weight(.semibold))
                Text(plan.blurb).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .buttonStyle(.bordered)
    }
}

@MainActor
final class PaywallWindowController {
    static let shared = PaywallWindowController()
    private var window: NSWindow?

    func show(kind: CaptureKind = .screenshot) {
        BillingStore.shared.blockedKind = kind
        BillingStore.shared.rolloverIfNeeded()
        if let window, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let hosting = NSHostingController(rootView: PaywallView())
        let window = NSWindow(contentViewController: hosting)
        window.title = "ScreenshotSticky"
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 600, height: 420))
        window.center()
        window.isReleasedWhenClosed = false
        GlassStyle.applyLightChrome(to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    func close() { window?.close() }
}
