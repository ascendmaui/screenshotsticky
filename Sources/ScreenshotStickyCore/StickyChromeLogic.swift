import Foundation

/// Pure minimize/expand state for the floating sticky strip (testable without AppKit UI).
public struct StickyChromeLogic: Equatable, Sendable {
    public var isMinimized: Bool

    public init(isMinimized: Bool = false) {
        self.isMinimized = isMinimized
    }

    public mutating func minimize() { isMinimized = true }
    public mutating func expand() { isMinimized = false }
    public mutating func toggle() { isMinimized.toggle() }

    /// Panel size for the floating strip in the given mode.
    public func panelSize(
        tileWidth: CGFloat,
        itemCount: Int,
        maxVisibleTiles: Int,
        screenHeight: CGFloat
    ) -> (width: CGFloat, height: CGFloat) {
        if isMinimized {
            return (168, 48)
        }
        let width = tileWidth + 44
        let controlsH: CGFloat = 210
        let cardH = tileWidth * 0.65 + 28 + 10
        let visible = min(max(itemCount, 0), max(maxVisibleTiles, 0))
        let tilesH: CGFloat = itemCount == 0 ? 60 : CGFloat(visible) * cardH + 16
        let height = min(controlsH + tilesH, max(screenHeight - 40, 120))
        return (width, height)
    }
}
