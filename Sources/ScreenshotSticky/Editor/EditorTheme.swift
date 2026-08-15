import SwiftUI
import AppKit

enum EditorTheme {
    static let toolbarHeight: CGFloat = 48
    static let sidebarWidth: CGFloat = 260
    static let corner: CGFloat = 12

    /// Clear-glass-adjacent studio chrome (matches sticky product language).
    static var panelBackground: Color {
        Color.white.opacity(0.08)
    }

    static var canvasBackground: Color {
        Color(red: 0.08, green: 0.09, blue: 0.12)
    }

    static var glassFill: Color {
        Color.white.opacity(0.12)
    }

    static var glassStroke: Color {
        Color.white.opacity(0.28)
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
