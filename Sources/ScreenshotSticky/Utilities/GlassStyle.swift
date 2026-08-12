import SwiftUI
import AppKit

/// Shared frosted-glass chrome: blur, transparency, rounded corners, black borders.
enum GlassStyle {
    static let corner: CGFloat = 14
    static let borderWidth: CGFloat = 1.25
    static let blackBorder = Color.black.opacity(0.85)
    static let fill = Color.white.opacity(0.08)

    static func panelBackground(corner: CGFloat = corner) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(.ultraThinMaterial)
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.white.opacity(0.04))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.black, lineWidth: borderWidth)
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

/// AppKit visual effect for floating panels.
final class GlassVisualEffectView: NSVisualEffectView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        material = .hudWindow
        blendingMode = .behindWindow
        state = .active
        wantsLayer = true
        layer?.cornerRadius = GlassStyle.corner
        layer?.masksToBounds = true
        layer?.borderWidth = GlassStyle.borderWidth
        layer?.borderColor = NSColor.black.cgColor
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

struct GlassBackgroundNSView: NSViewRepresentable {
    var corner: CGFloat = GlassStyle.corner

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.wantsLayer = true
        v.layer?.cornerRadius = corner
        v.layer?.masksToBounds = true
        v.layer?.borderWidth = GlassStyle.borderWidth
        v.layer?.borderColor = NSColor.black.cgColor
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.layer?.cornerRadius = corner
        nsView.layer?.borderColor = NSColor.black.cgColor
    }
}
