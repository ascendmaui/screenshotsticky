import CoreGraphics
import Foundation

/// Pure geometry helpers for region capture selection.
public enum RegionGeometry {
    /// Minimum accepted selection size in points.
    public static let minimumSelection: CGFloat = 8

    /// Normalize a drag rect (handles inverted drags) and reject tiny selections.
    /// - Returns: standardized rect if large enough, otherwise `nil`.
    public static func normalizeSelection(_ rect: CGRect, minimum: CGFloat = minimumSelection) -> CGRect? {
        let r = rect.standardized
        guard r.width >= minimum, r.height >= minimum else { return nil }
        return r
    }

    /// Clamp a rect into a container bounds (screen frame).
    public static func clamp(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        var r = rect.standardized
        if r.width > bounds.width { r.size.width = bounds.width }
        if r.height > bounds.height { r.size.height = bounds.height }
        if r.minX < bounds.minX { r.origin.x = bounds.minX }
        if r.minY < bounds.minY { r.origin.y = bounds.minY }
        if r.maxX > bounds.maxX { r.origin.x = bounds.maxX - r.width }
        if r.maxY > bounds.maxY { r.origin.y = bounds.maxY - r.height }
        return r
    }

    /// Map a global screen rect into a display-local pixel rect for cropping.
    public static func displayLocalCrop(
        globalRect: CGRect,
        displayBounds: CGRect,
        scale: CGFloat
    ) -> CGRect {
        let local = CGRect(
            x: (globalRect.minX - displayBounds.minX) * scale,
            y: (displayBounds.maxY - globalRect.maxY) * scale,
            width: globalRect.width * scale,
            height: globalRect.height * scale
        )
        return local.integral
    }
}
