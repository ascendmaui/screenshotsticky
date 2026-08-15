import SwiftUI
import AppKit

enum EditorTheme {
    static let toolbarHeight: CGFloat = 52
    static let sidebarWidth: CGFloat = 268
    static let corner: CGFloat = 16

    static var panelBackground: Color {
        Color.white.opacity(0.42)
    }

    static var canvasBackground: Color {
        Color(red: 0.93, green: 0.92, blue: 0.96)
    }

    static var glassFill: Color { Color.white.opacity(0.55) }
    static var glassStroke: Color { Color.white.opacity(0.78) }

    static var ink: Color { GlassStyle.ink }
    static var muted: Color { GlassStyle.muted }
}

struct EditorToolButton: View {
    let title: String
    let systemImage: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 28, height: 22)
                Text(title)
                    .font(.system(size: 9, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.white : GlassStyle.ink.opacity(0.78))
            .frame(width: 54, height: 46)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        selected
                            ? AnyShapeStyle(LinearGradient(
                                colors: [GlassStyle.ink, Color(red: 0.22, green: 0.18, blue: 0.30)],
                                startPoint: .top,
                                endPoint: .bottom
                            ))
                            : AnyShapeStyle(GlassStyle.chipFill())
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(selected ? 0.35 : 0.72), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(selected ? 0.16 : 0.04), radius: selected ? 6 : 2, y: 1)
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

struct EditorSectionHeader: View {
    let title: String
    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(GlassStyle.muted)
            .tracking(0.7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 6)
    }
}

struct EditorChip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(selected ? Color.white : GlassStyle.ink.opacity(0.78))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(
                        selected
                            ? AnyShapeStyle(GlassStyle.ink)
                            : AnyShapeStyle(Color.white.opacity(0.55))
                    )
                )
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct DropOverlay: View {
    let message: String
    var body: some View {
        ZStack {
            Color.white.opacity(0.18)
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 28, weight: .semibold))
                Text(message)
                    .font(.headline)
            }
            .foregroundStyle(GlassStyle.ink)
            .padding(26)
            .background(GlassStyle.panelBackground(corner: 20))
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .allowsHitTesting(false)
    }
}

struct GlassInkButton: View {
    let title: String
    var systemImage: String? = nil
    var prominent: Bool = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                }
                Text(title)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : GlassStyle.ink.opacity(0.86))
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(
                    prominent
                        ? AnyShapeStyle(LinearGradient(
                            colors: [GlassStyle.ink, Color(red: 0.20, green: 0.16, blue: 0.28)],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                        : AnyShapeStyle(Color.white.opacity(0.55))
                )
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
