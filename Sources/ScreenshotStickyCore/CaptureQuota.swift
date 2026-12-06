import Foundation

public enum BillingPlan: String, Codable, CaseIterable, Sendable {
    case none
    case free
    case trial
    case hosted
    case premium
    // Hidden legacy plan ids kept so existing subscribers still decode cleanly.
    case starter
    case plus
    case pro
    case founding
    case unlimited
    case lifetime

    public var displayName: String {
        switch self {
        case .none: return "Not connected"
        case .free: return "Free"
        case .trial: return "14-day free trial"
        case .hosted: return "Hosted"
        case .premium: return "Premium"
        case .starter, .plus, .pro, .founding: return "Hosted (Legacy)"
        case .unlimited, .lifetime: return "Premium (Legacy)"
        }
    }

    /// `nil` means unlimited.
    public var monthlyScreenshotLimit: Int? {
        switch self {
        case .none: return 0
        case .free: return 75
        case .trial, .premium, .unlimited, .lifetime: return nil
        case .starter: return 200
        case .hosted, .plus, .pro, .founding: return 1000
        }
    }

    public var monthlyVideoLimit: Int? {
        switch self {
        case .none: return 0
        case .free: return 8
        case .trial, .premium, .unlimited, .lifetime: return nil
        case .starter: return 50
        case .plus: return 500
        case .hosted, .pro, .founding: return 100
        }
    }

    public var isUnlimited: Bool {
        monthlyScreenshotLimit == nil && monthlyVideoLimit == nil
    }

    public var monthlyPriceUSD: String {
        switch self {
        case .none, .free, .trial: return "$0"
        case .hosted: return "$5"
        case .premium: return "$4.99"
        case .starter: return "$1"
        case .founding: return "$5"
        case .pro: return "$8"
        case .plus: return "$9"
        case .unlimited: return "$16"
        case .lifetime: return "$39"
        }
    }

    public var blurb: String {
        switch self {
        case .none: return "Sign in to start a free 14-day trial"
        case .free: return "Self-host free under MIT or upgrade to Hosted"
        case .trial: return "Free 14-day trial"
        case .hosted: return "Signed & notarized app, auto updates, 1,000 screenshots · 100 recordings/mo"
        case .premium: return "Everything in Hosted · unlimited screenshots & recordings · priority support"
        case .starter, .plus, .pro, .founding: return "Legacy hosted plan"
        case .unlimited, .lifetime: return "Legacy premium plan"
        }
    }

    public static func fromEntitlementId(_ raw: String) -> BillingPlan {
        switch raw.lowercased() {
        case "free": return .free
        case "trial": return .trial
        case "hosted": return .hosted
        case "premium": return .premium
        case "starter": return .starter
        case "plus": return .plus
        case "pro": return .pro
        case "founding": return .founding
        case "unlimited": return .unlimited
        case "lifetime": return .lifetime
        default: return .none
        }
    }
}

public enum CaptureQuota {
    public static func monthKey(for date: Date = Date(), calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", components.year ?? 0, components.month ?? 0)
    }

    public static func canCapture(used: Int, limit: Int?) -> Bool {
        guard let limit else { return true }
        return used < limit
    }

    public static func remaining(used: Int, limit: Int?) -> Int? {
        guard let limit else { return nil }
        return max(0, limit - used)
    }

    public static func fraction(used: Int, limit: Int?) -> Double {
        guard let limit, limit > 0 else { return limit == nil ? 0 : 1 }
        return min(1, Double(used) / Double(limit))
    }
}
