import Foundation

public enum BillingPlan: String, Codable, CaseIterable, Sendable {
    case none
    case free
    case trial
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
        case .trial: return "Unlimited trial"
        case .starter: return "Starter"
        case .plus: return "Plus"
        case .pro: return "Pro"
        case .founding: return "Founding Pro"
        case .unlimited: return "Unlimited"
        case .lifetime: return "Lifetime"
        }
    }

    /// `nil` means unlimited.
    public var monthlyScreenshotLimit: Int? {
        switch self {
        case .none: return 0
        case .free: return 75
        case .trial, .unlimited, .lifetime: return nil
        case .starter: return 200
        case .plus, .pro, .founding: return 1000
        }
    }

    public var monthlyVideoLimit: Int? {
        switch self {
        case .none: return 0
        case .free: return 8
        case .trial, .unlimited, .lifetime: return nil
        case .starter: return 50
        case .plus: return 500
        case .pro, .founding: return 100
        }
    }

    public var monthlyPriceUSD: Int {
        switch self {
        case .none, .free, .trial: return 0
        case .starter: return 1
        case .founding: return 5
        case .pro: return 8
        case .plus: return 9
        case .unlimited: return 16
        case .lifetime: return 39
        }
    }

    public var blurb: String {
        switch self {
        case .none: return "Sign in to start a 14-day unlimited trial"
        case .free: return "75 screenshots · 8 recordings"
        case .trial: return "14-day unlimited trial"
        case .starter: return "Legacy Starter"
        case .plus: return "Legacy Plus"
        case .pro: return "1,000 screenshots · 100 recordings"
        case .founding: return "Founding Pro · $5/mo locked"
        case .unlimited: return "Unlimited screenshots and recordings"
        case .lifetime: return "Pay once · unlimited forever"
        }
    }

    public static func fromEntitlementId(_ raw: String) -> BillingPlan {
        switch raw.lowercased() {
        case "free": return .free
        case "trial": return .trial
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
