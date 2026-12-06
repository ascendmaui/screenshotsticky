import CoreImage
import CoreGraphics

/// Pure CIFilter graph for region redaction.
///
/// Given a source `CIImage` and a list of `RedactionRegion`s (normalized 0..1),
/// builds the filtered output by compositing a blurred or solid region over the
/// source for each rectangle. No AVFoundation here — trivially unit-testable with
/// synthetic CIImages.
public enum RedactionFilterGraph {
    /// Maximum Gaussian blur radius applied at strength 1.0.
    public static let maxBlurRadius: CGFloat = 60

    /// Apply all regions to `image` and return the filtered CIImage.
    /// - Parameters:
    ///   - regions: redaction rectangles in normalized 0..1 coordinates.
    ///   - image: source image (extent defines output size).
    /// - Returns: source with each region blurred or solid-boxed.
    public static func apply(regions: [RedactionRegion], to image: CIImage) -> CIImage {
        var output = image
        for region in regions {
            output = apply(region: region, to: output)
        }
        return output
    }

    private static func apply(region: RedactionRegion, to image: CIImage) -> CIImage {
        let rect = redactedPixelRect(normalized: region.rect, imageSize: image.extent.size)
        guard rect.width > 0, rect.height > 0 else { return image }

        switch region.kind {
        case .blur(let strength):
            return applyBlur(regionRect: rect, strength: strength, to: image)
        case .solid(let color):
            return applySolid(regionRect: rect, color: color, to: image)
        }
    }

    /// Blur `rect` of `image` using CIGaussianBlur clamped to extent, cropped to the rect,
    /// composited over the source with CISourceOverCompositing.
    private static func applyBlur(regionRect: CGRect, strength: CGFloat, to image: CIImage) -> CIImage {
        let radius = max(0, min(1, CGFloat(strength))) * maxBlurRadius
        let blurred = image.applyingFilter("CIGaussianBlur", parameters: ["inputRadius": radius])
        let cropped = blurred.cropped(to: regionRect)
        return cropped.composited(over: image)
    }

    /// Fill `rect` of `image` with a solid color, composited over the source.
    ///
    /// Draws the source into a bitmap context and fills `regionRect` directly, so
    /// the solid color is localized exactly to `regionRect` (CI compositing does not
    /// confine a source image to its extent and tints the whole image).
    private static func applySolid(regionRect: CGRect, color: CGColor, to image: CIImage) -> CIImage {
        guard let sourceCG = CIContext(options: nil).createCGImage(image, from: image.extent) else {
            return image
        }
        let width = Int(image.extent.width), height = Int(image.extent.height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return image
        }
        // CGBitmapContext data is top-down (row 0 = top) and its CTM maps user space
        // (bottom-left origin) to data, so drawing/filling in top-left coordinates
        // lines up with CIImage coordinates directly.
        ctx.draw(sourceCG, in: CGRect(origin: .zero, size: image.extent.size))
        ctx.setFillColor(color)
        ctx.fill(regionRect)
        guard let result = ctx.makeImage() else { return image }
        return CIImage(cgImage: result)
    }
}
