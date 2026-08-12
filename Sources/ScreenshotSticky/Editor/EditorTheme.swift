import SwiftUI
import AppKit

enum EditorTheme {
    static let toolbarHeight: CGFloat = 48
    static let sidebarWidth: CGFloat = 260
    static let corner: CGFloat = 12

    static var panelBackground: Color {
        Color(nsColor: .controlBackgroundColor).opacity(0.55)
    }

    static var canvasBackground: Color {
        Color(nsColor: .underPageBackgroundColor)
    }
}

enum StudioTheme {
    static let bg = Color(red: 0.102, green: 0.102, blue: 0.106)
    static let panel = Color(red: 0.145, green: 0.145, blue: 0.150)
    static let raised = Color(red: 0.18, green: 0.18, blue: 0.19)
    static let export = Color(red: 0.23, green: 0.48, blue: 0.98)
    static let clipPurple = Color(red: 0.55, green: 0.42, blue: 0.95)
    static let clipPink = Color(red: 0.95, green: 0.45, blue: 0.70)
    static let clipBlue = Color(red: 0.23, green: 0.51, blue: 0.98)
    static let clipTeal = Color(red: 0.18, green: 0.78, blue: 0.72)

    static var shotGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.38, green: 0.64, blue: 1.0), Color(red: 0.18, green: 0.44, blue: 0.91)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var recGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.64, green: 0.44, blue: 0.98), Color(red: 0.43, green: 0.25, blue: 0.88)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    static var stopGradient: LinearGradient {
        LinearGradient(
            colors: [Color(red: 0.95, green: 0.35, blue: 0.38), Color(red: 0.78, green: 0.12, blue: 0.18)],
            startPoint: .top,
            endPoint: .bottom
        )
    }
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
                    .font(.system(size: 9, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.accentColor : Color.primary.opacity(0.85))
            .frame(width: 54, height: 44)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.35) : Color.clear, lineWidth: 1)
            )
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
            .foregroundStyle(.secondary)
            .tracking(0.6)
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
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    Capsule().fill(selected ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.06))
                )
                .overlay(Capsule().strokeBorder(selected ? Color.accentColor.opacity(0.4) : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct DropOverlay: View {
    let message: String
    var body: some View {
        ZStack {
            Color.accentColor.opacity(0.12)
            VStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 28, weight: .semibold))
                Text(message)
                    .font(.headline)
            }
            .padding(24)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .allowsHitTesting(false)
    }
}
