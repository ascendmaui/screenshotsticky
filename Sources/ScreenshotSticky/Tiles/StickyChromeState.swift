import Foundation
import Combine

extension Notification.Name {
    static let stickyChromeChanged = Notification.Name("ScreenshotSticky.stickyChromeChanged")
}

/// Shared UI chrome for the floating sticky strip (minimize / expand).
@MainActor
final class StickyChromeState: ObservableObject {
    static let shared = StickyChromeState()

    @Published var isMinimized = false {
        didSet {
            NotificationCenter.default.post(name: .stickyChromeChanged, object: nil)
        }
    }

    private init() {}

    func minimize() { isMinimized = true }
    func expand() { isMinimized = false }
    func toggle() { isMinimized.toggle() }
}
