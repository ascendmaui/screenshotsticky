import CoreGraphics
import Foundation

/// A single redaction rectangle applied to a video frame.
///
/// `rect` is stored in normalized 0..1 coordinates (origin top-left) so it maps
/// correctly to any output resolution. The rect is fixed for the whole clip.
public struct RedactionRegion: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// Normalized rectangle in 0..1, origin top-left, width/height in 0..1.
    public var rect: CGRect
    public var kind: Kind

    public enum Kind: Sendable, Equatable {
        /// Gaussian blur strength in 0..1 (0 = no blur, 1 = max blur).
        case blur(strength: CGFloat)
        /// Solid box fill color.
        case solid(color: CGColor)
    }

    public init(id: UUID = UUID(), rect: CGRect, kind: Kind) {
        self.id = id
        self.rect = rect
        self.kind = kind
    }

    /// Clamp the normalized rect into the unit square 0..1 (defensive).
    public func clampedToUnit() -> CGRect {
        var r = rect
        r.origin.x = max(0, min(1, r.origin.x))
        r.origin.y = max(0, min(1, r.origin.y))
        r.size.width = max(0, min(1, r.size.width))
        r.size.height = max(0, min(1, r.size.height))
        if r.origin.x + r.size.width > 1 { r.size.width = 1 - r.origin.x }
        if r.origin.y + r.size.height > 1 { r.size.height = 1 - r.origin.y }
        return r
    }
}

/// Map a normalized 0..1 rect to a pixel rect in image space (origin top-left).
public func redactedPixelRect(normalized: CGRect, imageSize: CGSize) -> CGRect {
    var n = normalized
    n.origin.x = max(0, min(1, n.origin.x))
    n.origin.y = max(0, min(1, n.origin.y))
    n.size.width = max(0, min(1, n.size.width))
    n.size.height = max(0, min(1, n.size.height))
    if n.origin.x + n.size.width > 1 { n.size.width = 1 - n.origin.x }
    if n.origin.y + n.size.height > 1 { n.size.height = 1 - n.origin.y }
    return CGRect(
        x: n.origin.x * imageSize.width,
        y: n.origin.y * imageSize.height,
        width: n.size.width * imageSize.width,
        height: n.size.height * imageSize.height
    ).integral
}
