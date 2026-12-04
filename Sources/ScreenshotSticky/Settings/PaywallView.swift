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
                Text("Sign in to start a free 14-day hosted trial ($5/month after), or self-host free under the MIT License.")
                    .foregroundStyle(GlassStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Sign in and connect…") { billing.openSignIn() }
                    Button("Self-host free ($0)") { billing.openSelfHost() }
                }
                TextField("Or paste a Mac app key", text: $billing.deviceToken)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { billing.applyDeviceToken(billing.deviceToken) }
                Button("Connect key") { billing.applyDeviceToken(billing.deviceToken) }
            } else {
                Text(billing.trialActive
                     ? "Your free 14-day trial is active. Continue on Hosted ($5/month) after day 14, or self-host free under the MIT License."
                     : "You reached your monthly limit. Upgrade to Hosted ($5/month) for 1,000 screenshots and 100 recordings per month, or self-host free under the MIT License.")
                    .foregroundStyle(GlassStyle.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 10) {
                    planButton(.hosted)
                    premiumComingSoonButton
                    selfHostButton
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
        .frame(width: 600)
        .background(EditorTheme.canvasBackground)
        .preferredColorScheme(.light)
    }

    private var title: String {
        if !billing.isSignedIn { return "Sign in to capture" }
        if billing.trialActive { return "14-day free trial active" }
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
                Text("$\(plan.monthlyPriceUSD)/month")
                    .font(.subheadline.weight(.semibold))
                Text(plan.blurb).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .buttonStyle(.bordered)
    }

    private var premiumComingSoonButton: some View {
        Button {
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Premium — coming soon").font(.headline)
                Text("$10/month")
                    .font(.subheadline.weight(.semibold))
                Text(BillingPlan.premium.blurb).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
        .buttonStyle(.bordered)
        .disabled(true)
    }

    private var selfHostButton: some View {
        Button {
            billing.openSelfHost()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Free & open source").font(.headline)
                Text("$0 · Self-host")
                    .font(.subheadline.weight(.semibold))
                Text("Build from source under the MIT License").font(.caption).foregroundStyle(.secondary)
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
        window.setContentSize(NSSize(width: 620, height: 440))
        window.center()
        window.isReleasedWhenClosed = false
        GlassStyle.applyLightChrome(to: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = window
    }

    func close() { window?.close() }
}
