import SwiftUI
import AppKit

/// Clear glass — translucent, subtle blur, crisp rim.
/// Not milky frosted; desktop shows through.
enum GlassStyle {
    static let corner: CGFloat = 18
    static let borderWidth: CGFloat = 1
    static let softBorder = Color.white.opacity(0.65)
    static let fill = Color.white.opacity(0.08)

    /// Clear desktop-blur glass for floating panels.
    static func panelBackground(corner: CGFloat = corner) -> some View {
        ZStack {
            // Thin real blur of content behind the window
            GlassBackdrop(corner: corner, style: .clear)

            // Barely-there tint so it reads as glass, not a hole
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.14),
                            Color.white.opacity(0.04),
                            Color.white.opacity(0.02)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            // Top specular highlight (glass edge catch-light)
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.85),
                            Color.white.opacity(0.28),
                            Color.white.opacity(0.12)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: borderWidth
                )

            // Soft inner rim — depth without frost
            RoundedRectangle(cornerRadius: corner - 0.5, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5)
                .padding(1)
        }
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.14), radius: 18, y: 8)
        .shadow(color: Color.black.opacity(0.06), radius: 4, y: 1)
    }

    /// Capsule-friendly clear glass (minimized pill).
    static func pillBackground() -> some View {
        ZStack {
            GlassBackdrop(corner: 999, isCapsule: true, style: .clear)

            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.16),
                            Color.white.opacity(0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )

            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.88),
                            Color.white.opacity(0.22)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: borderWidth
                )
        }
        .compositingGroup()
        .shadow(color: Color.black.opacity(0.14), radius: 12, y: 5)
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

// MARK: - AppKit clear-glass backdrop

enum GlassBackdropStyle {
    /// Thin, see-through blur
    case clear
    /// Slightly denser (rarely used)
    case soft
}

/// NSVisualEffectView that blurs desktop content behind a floating panel.
struct GlassBackdrop: NSViewRepresentable {
    var corner: CGFloat = GlassStyle.corner
    var isCapsule: Bool = false
    var style: GlassBackdropStyle = .clear

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = ClippingVisualEffectView()
        configure(v)
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        configure(nsView)
    }

    private func configure(_ v: NSVisualEffectView) {
        // Light glass even in dark mode
        v.appearance = NSAppearance(named: .vibrantLight)

        switch style {
        case .clear:
            // Thinner materials read clearer than .hudWindow / .sidebar
            v.material = .headerView
            // Let more of the desktop show through the blur layer
            v.alphaValue = 0.72
        case .soft:
            v.material = .menu
            v.alphaValue = 0.88
        }

        v.blendingMode = .behindWindow
        // Stay blurred even when the panel isn’t key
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

/// Updates capsule corner radius when bounds change.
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

    /// Avoid the system painting an opaque fill under the material.
    override var allowsVibrancy: Bool { true }
}

final class GlassVisualEffectView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        appearance = NSAppearance(named: .vibrantLight)
        material = .headerView
        blendingMode = .behindWindow
        state = .active
        alphaValue = 0.72
        wantsLayer = true
        layer?.cornerRadius = GlassStyle.corner
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.55).cgColor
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
        v.material = .headerView
        v.blendingMode = .behindWindow
        v.state = .active
        v.alphaValue = 0.72
        v.wantsLayer = true
        v.layer?.cornerRadius = corner
        v.layer?.cornerCurve = .continuous
        v.layer?.masksToBounds = true
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.layer?.cornerRadius = corner
        nsView.material = .headerView
        nsView.state = .active
        nsView.blendingMode = .behindWindow
        nsView.alphaValue = 0.72
    }
}
