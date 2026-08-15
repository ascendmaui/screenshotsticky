import Foundation
import Combine
import ScreenshotStickyCore

extension Notification.Name {
    static let stickyChromeChanged = Notification.Name("ScreenshotSticky.stickyChromeChanged")
}

/// Shared UI chrome for the floating sticky strip (minimize / expand).
@MainActor
final class StickyChromeState: ObservableObject {
    static let shared = StickyChromeState()

    /// Backing pure logic (shared with unit tests via ScreenshotStickyCore).
    private(set) var logic = StickyChromeLogic()

    @Published var isMinimized = false {
        didSet {
            logic.isMinimized = isMinimized
            NotificationCenter.default.post(name: .stickyChromeChanged, object: nil)
        }
    }

    private init() {}

    func minimize() {
        logic.minimize()
        isMinimized = logic.isMinimized
    }

    func expand() {
        logic.expand()
        isMinimized = logic.isMinimized
    }

    func toggle() {
        logic.toggle()
        isMinimized = logic.isMinimized
    }
}
