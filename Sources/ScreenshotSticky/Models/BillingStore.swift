import Foundation
import AppKit
import ScreenshotStickyCore

@MainActor
final class BillingStore: ObservableObject {
    static let shared = BillingStore()
    static let siteURL = URL(string: "https://screenshotsticky.vercel.app")!

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let email = "billingEmail"
        static let name = "billingName"
        static let plan = "billingPlan"
        static let monthKey = "billingMonthKey"
        static let shots = "billingScreenshotsThisMonth"
        static let videos = "billingVideosThisMonth"
        static let token = "billingDeviceToken"
        static let status = "billingStatus"
        static let periodEnd = "billingPeriodEnd"
        static let paid = "billingPaid"
    }

    @Published var accountEmail: String { didSet { defaults.set(accountEmail, forKey: Keys.email) } }
    @Published var accountName: String { didSet { defaults.set(accountName, forKey: Keys.name) } }
    @Published var plan: BillingPlan { didSet { defaults.set(plan.rawValue, forKey: Keys.plan) } }
    @Published var monthKey: String { didSet { defaults.set(monthKey, forKey: Keys.monthKey) } }
    @Published var screenshotsUsed: Int { didSet { defaults.set(screenshotsUsed, forKey: Keys.shots) } }
    @Published var videosUsed: Int { didSet { defaults.set(videosUsed, forKey: Keys.videos) } }
    @Published var deviceToken: String { didSet { defaults.set(deviceToken, forKey: Keys.token) } }
    @Published var status: String { didSet { defaults.set(status, forKey: Keys.status) } }
    @Published var currentPeriodEnd: Date? {
        didSet { defaults.set(currentPeriodEnd?.timeIntervalSince1970 ?? 0, forKey: Keys.periodEnd) }
    }
    @Published var paid: Bool { didSet { defaults.set(paid, forKey: Keys.paid) } }
    @Published var lifetime = false
    @Published var trialActive = false
    @Published var trialEndsAt: Date?
    @Published var lastMessage: String = ""
    @Published var isBusy = false
    @Published var blockedKind: CaptureKind = .screenshot
    private var clipboardWatchGeneration = 0

    private init() {
        accountEmail = defaults.string(forKey: Keys.email) ?? ""
        accountName = defaults.string(forKey: Keys.name) ?? ""
        plan = BillingPlan.fromEntitlementId(defaults.string(forKey: Keys.plan) ?? "none")
        monthKey = defaults.string(forKey: Keys.monthKey) ?? CaptureQuota.monthKey()
        screenshotsUsed = defaults.integer(forKey: Keys.shots)
        videosUsed = defaults.integer(forKey: Keys.videos)
        deviceToken = defaults.string(forKey: Keys.token) ?? ""
        status = defaults.string(forKey: Keys.status) ?? "none"
        let period = defaults.double(forKey: Keys.periodEnd)
        currentPeriodEnd = period > 0 ? Date(timeIntervalSince1970: period) : nil
        paid = defaults.bool(forKey: Keys.paid)
        rolloverIfNeeded()
    }

    var isSignedIn: Bool { !deviceToken.isEmpty }

    var hasPaidAccess: Bool {
        if lifetime { return true }
        if paid, status == "active" || status == "trialing" {
            if let end = currentPeriodEnd, end < Date() { return false }
            return true
        }
        return false
    }

    /// True when the account is on Premium (or legacy Unlimited/Lifetime), which unlocks Pro Tools.
    var hasProTools: Bool {
        lifetime || plan == .premium || plan == .unlimited || plan == .lifetime
    }

    var hasCaptureAccess: Bool {
        isSignedIn && (hasPaidAccess || trialActive || plan == .free || plan == .trial)
    }

    func used(_ kind: CaptureKind) -> Int {
        kind == .video ? videosUsed : screenshotsUsed
    }

    func usageLabel(_ kind: CaptureKind) -> String {
        let used = used(kind)
        if let limit = kind == .video ? plan.monthlyVideoLimit : plan.monthlyScreenshotLimit {
            return "\(used) / \(limit)"
        }
        return "\(used) used · unlimited"
    }

    func screenshotSummary() -> String { "Screenshots  \(usageLabel(.screenshot))" }
    func videoSummary() -> String { "Recordings  \(usageLabel(.video))" }

    var usageSummary: String {
        "\(screenshotSummary())   ·   \(videoSummary())"
    }

    func rolloverIfNeeded() {
        let current = CaptureQuota.monthKey()
        if monthKey != current {
            monthKey = current
            screenshotsUsed = 0
            videosUsed = 0
        }
    }

    func canStartCapture(_ kind: CaptureKind) -> Bool {
        rolloverIfNeeded()
        guard isSignedIn else { return false }
        if trialActive || lifetime || plan.isUnlimited {
            return true
        }
        let limit = kind == .video ? plan.monthlyVideoLimit : plan.monthlyScreenshotLimit
        return CaptureQuota.canCapture(used: used(kind), limit: limit)
    }

    func recordCapture(_ kind: CaptureKind) {
        rolloverIfNeeded()
        if kind == .video {
            videosUsed += 1
        } else {
            screenshotsUsed += 1
        }
        Task { await reportUsage(kind) }
    }

    func openSignIn() {
        lastMessage = "Finish signing in in the browser. This Mac connects automatically."
        var components = URLComponents(url: Self.siteURL.appendingPathComponent("connect-mac"), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "from", value: "mac")]
        NSWorkspace.shared.open(components.url ?? Self.siteURL.appendingPathComponent("connect-mac"))
        beginClipboardWatch()
    }

    func openPricing() {
        NSWorkspace.shared.open(Self.siteURL.appendingPathComponent("pricing"))
    }

    func openSelfHost() {
        NSWorkspace.shared.open(URL(string: "https://screenshotsticky.vercel.app/#self-host")!)
    }

    func beginClipboardWatch(seconds: Int = 180) {
        clipboardWatchGeneration += 1
        let generation = clipboardWatchGeneration
        Task { @MainActor in
            for _ in 0..<(max(1, seconds / 2)) {
                guard generation == clipboardWatchGeneration else { return }
                if isSignedIn { return }
                if let token = Self.tokenFromPasteboard() {
                    applyDeviceToken(token)
                    return
                }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    func stopClipboardWatch() {
        clipboardWatchGeneration += 1
    }

    func applyDeviceToken(_ raw: String) {
        guard let token = Self.extractDeviceToken(from: raw) else {
            lastMessage = "That does not look like a Mac app key."
            return
        }
        let changed = deviceToken != token
        deviceToken = token
        stopClipboardWatch()
        Task { await refreshEntitlement() }
        if changed {
            NotificationCenter.default.post(name: .accountConnected, object: nil)
        }
    }

    func handleIncomingURL(_ url: URL) {
        guard url.scheme == "screenshotsticky" else { return }
        if let token = Self.token(from: url) {
            applyDeviceToken(token)
            NSApp.activate(ignoringOtherApps: true)
            SettingsWindowController.shared.show(planTab: true)
        } else {
            beginClipboardWatch()
            ConnectWindowController.shared.show()
        }
    }

    static func tokenFromPasteboard() -> String? {
        guard let raw = NSPasteboard.general.string(forType: .string) else { return nil }
        return extractDeviceToken(from: raw)
    }

    static func token(from url: URL) -> String? {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        if let raw = items?.first(where: { $0.name == "token" })?.value {
            return extractDeviceToken(from: raw)
        }
        return extractDeviceToken(from: url.absoluteString)
    }

    static func extractDeviceToken(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("ss1.") {
            let compact = trimmed.split(whereSeparator: { $0.isNewline || $0.isWhitespace }).first.map(String.init) ?? trimmed
            return compact.hasPrefix("ss1.") ? compact : nil
        }
        if let decoded = trimmed.removingPercentEncoding, decoded != trimmed {
            return extractDeviceToken(from: decoded)
        }
        if let url = URL(string: trimmed),
           url.scheme == "screenshotsticky",
           let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
           let value = items.first(where: { $0.name == "token" })?.value {
            return extractDeviceToken(from: value)
        }
        return nil
    }

    func refreshEntitlement() async {
        guard isSignedIn else {
            lastMessage = "Sign in in the browser to connect this Mac."
            return
        }
        isBusy = true
        defer { isBusy = false }
        do {
            let result = try await Self.getJSON(path: "api/me", token: deviceToken)
            apply(result)
            lastMessage = "Synced \(plan.displayName)."
        } catch {
            lastMessage = error.localizedDescription
        }
    }

    func startCheckout(plan chosen: BillingPlan) async {
        guard chosen == .hosted else { return }
        openPricing()
    }

    func openPortal() async {
        NSWorkspace.shared.open(Self.siteURL.appendingPathComponent("account"))
    }

    func signOut() {
        stopClipboardWatch()
        deviceToken = ""
        accountEmail = ""
        accountName = ""
        plan = .none
        status = "none"
        paid = false
        lifetime = false
        trialActive = false
        trialEndsAt = nil
        currentPeriodEnd = nil
        lastMessage = "Signed out on this Mac."
    }

    private func reportUsage(_ kind: CaptureKind) async {
        guard isSignedIn else { return }
        do {
            let result = try await Self.postJSON(
                path: "api/usage",
                token: deviceToken,
                body: ["kind": kind.rawValue]
            )
            if let account = result["account"] as? [String: Any] {
                apply(account)
            }
        } catch {
            // Local count still stands if the Mac is offline.
        }
    }

    private func apply(_ json: [String: Any]) {
        if let email = json["email"] as? String, !email.isEmpty { accountEmail = email }
        if let name = json["name"] as? String, !name.isEmpty { accountName = name }
        if let raw = json["plan"] as? String { plan = BillingPlan.fromEntitlementId(raw) }
        if let raw = json["status"] as? String { status = raw }
        if let flag = json["paid"] as? Bool {
            paid = flag
        } else {
            paid = status == "active" || status == "trialing"
        }
        if let flag = json["lifetime"] as? Bool { lifetime = flag }
        if let flag = json["trialActive"] as? Bool {
            trialActive = flag
        } else {
            trialActive = status == "trialing" && !paid && !lifetime
        }
        if let end = json["trialEndsAt"] as? Int {
            trialEndsAt = Date(timeIntervalSince1970: TimeInterval(end))
        }
        if let end = json["currentPeriodEnd"] as? Int {
            currentPeriodEnd = Date(timeIntervalSince1970: TimeInterval(end))
        }
        if let usage = json["usage"] as? [String: Any] {
            if let month = usage["month"] as? String { monthKey = month }
            if let shots = usage["screenshots"] as? Int { screenshotsUsed = shots }
            if let videos = usage["videos"] as? Int { videosUsed = videos }
        }
    }

    private static func getJSON(path: String, token: String) async throws -> [String: Any] {
        var request = URLRequest(url: siteURL.appendingPathComponent(path))
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return try await send(request)
    }

    private static func postJSON(path: String, token: String, body: [String: String]) async throws -> [String: Any] {
        var request = URLRequest(url: siteURL.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(request)
    }

    private static func send(_ request: URLRequest) async throws -> [String: Any] {
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        if let error = json["error"] as? String {
            throw NSError(domain: "Billing", code: 1, userInfo: [NSLocalizedDescriptionKey: error])
        }
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return json
    }
}

extension Notification.Name {
    static let accountConnected = Notification.Name("ScreenshotSticky.accountConnected")
}
