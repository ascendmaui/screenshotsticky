import SwiftUI
import AppKit

/// Glossy frosted glass — light, specular, lavender-tinted (product mock look).
enum GlassStyle {
    static let corner: CGFloat = 22
    static let borderWidth: CGFloat = 1.15

    static let ink = Color(red: 0.12, green: 0.11, blue: 0.16)
    static let muted = Color(red: 0.38, green: 0.35, blue: 0.44)
    static let lilac = Color(red: 0.55, green: 0.48, blue: 0.78)
    static let lilacSoft = Color(red: 0.78, green: 0.72, blue: 0.92)
    static let peach = Color(red: 0.95, green: 0.82, blue: 0.76)
    static let mint = Color(red: 0.74, green: 0.90, blue: 0.84)
    static let cream = Color(red: 0.97, green: 0.95, blue: 0.99)

    static let softBorder = Color.white.opacity(0.78)
    static let fill = Color.white.opacity(0.28)

    /// Desktop-blur glossy glass for floating panels.
    static func panelBackground(corner: CGFloat = corner) -> some View {
        ZStack {
            GlassBackdrop(corner: corner, style: .soft)

            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.62),
                            Color.white.opacity(0.28),
                            lilacSoft.opacity(0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Specular catch-light along the top edge
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.98),
                            Color.white.opacity(0.45),
                            lilac.opacity(0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: borderWidth
                )

            RoundedRectangle(cornerRadius: max(0, corner - 1.2), style: .continuous)
                .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.6)
                .padding(1.4)
        }
        .compositingGroup()
        .shadow(color: Color(red: 0.35, green: 0.28, blue: 0.5).opacity(0.18), radius: 22, y: 10)
        .shadow(color: Color.black.opacity(0.08), radius: 4, y: 1)
    }

    static func pillBackground() -> some View {
        ZStack {
            GlassBackdrop(corner: 999, isCapsule: true, style: .soft)

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.70),
                            Color.white.opacity(0.28)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.98),
                            Color.white.opacity(0.32)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: borderWidth
                )
        }
        .compositingGroup()
        .shadow(color: Color(red: 0.35, green: 0.28, blue: 0.5).opacity(0.16), radius: 14, y: 6)
    }

    static func chipFill(_ tint: Color = .white) -> LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.72), tint.opacity(0.35)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// Force light glass chrome on titled windows (studios, settings).
    static func applyLightChrome(to window: NSWindow) {
        window.appearance = NSAppearance(named: .vibrantLight)
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(calibratedRed: 0.94, green: 0.93, blue: 0.97, alpha: 1)
        window.isOpaque = false
        if let cv = window.contentView {
            cv.wantsLayer = true
            cv.layer?.backgroundColor = NSColor.clear.cgColor
        }
    }
}

struct GlassPanelModifier: ViewModifier {
    var corner: CGFloat = GlassStyle.corner

    func body(content: Content) -> some View {
        content
            .background(GlassStyle.panelBackground(corner: corner))
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }
}

extension View {
    func glassPanel(corner: CGFloat = GlassStyle.corner) -> some View {
        modifier(GlassPanelModifier(corner: corner))
    }
}

enum GlassBackdropStyle {
    case clear
    case soft
}

struct GlassBackdrop: NSViewRepresentable {
    var corner: CGFloat = GlassStyle.corner
    var isCapsule: Bool = false
    var style: GlassBackdropStyle = .soft

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = ClippingVisualEffectView()
        configure(v)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        configure(nsView)
    }

    private func configure(_ v: NSVisualEffectView) {
        v.appearance = NSAppearance(named: .vibrantLight)
        switch style {
        case .clear:
            v.material = .headerView
            v.alphaValue = 0.82
        case .soft:
            v.material = .popover
            v.alphaValue = 0.94
        }
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.masksToBounds = true
        v.layer?.cornerCurve = .continuous
        v.layer?.backgroundColor = NSColor.clear.cgColor

        if let clip = v as? ClippingVisualEffectView {
            clip.usesCapsule = isCapsule
            clip.fixedCorner = corner
            clip.clearStyle = (style == .clear)
        }

        if isCapsule {
            v.layer?.cornerRadius = min(max(v.bounds.height, 1), max(v.bounds.width, 1)) / 2
        } else {
            v.layer?.cornerRadius = corner
        }
    }
}

private final class ClippingVisualEffectView: NSVisualEffectView {
    var usesCapsule = false
    var fixedCorner: CGFloat = GlassStyle.corner
    var clearStyle = true

    override func layout() {
        super.layout()
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = NSColor.clear.cgColor
        if usesCapsule {
            layer?.cornerRadius = min(bounds.height, bounds.width) / 2
        } else {
            layer?.cornerRadius = fixedCorner
        }
    }

    override var allowsVibrancy: Bool { true }
}

final class GlassVisualEffectView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .vibrantLight)
        material = .popover
        blendingMode = .behindWindow
        state = .active
        alphaValue = 0.94
        wantsLayer = true
        layer?.cornerRadius = GlassStyle.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct GlassBackgroundNSView: NSViewRepresentable {
    var corner: CGFloat = GlassStyle.corner

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.appearance = NSAppearance(named: .vibrantLight)
        v.material = .popover
        v.blendingMode = .behindWindow
        v.state = .active
        v.alphaValue = 0.94
        v.wantsLayer = true
        v.layer?.cornerRadius = corner
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.layer?.cornerRadius = corner
        nsView.material = .popover
        nsView.state = .active
        nsView.blendingMode = .behindWindow
        nsView.alphaValue = 0.94
    }
}
