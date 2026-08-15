import SwiftUI
import AppKit

/// Floating sticky strip — full glass panel or compact pill when minimized.
struct ControlStripView: View {
    @ObservedObject var store: TileStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var perms: PermissionsManager
    @ObservedObject var chrome: StickyChromeState

    var onScreenshot: () -> Void
    var onToggleRecord: () -> Void
    var onRegionShot: () -> Void
    var onRegionRec: () -> Void
    var onSingleClick: (CaptureItem) -> Void
    var onDoubleClick: (CaptureItem) -> Void
    var onDismiss: (CaptureItem) -> Void
    var onClearAll: () -> Void
    var onSetup: () -> Void

    private let spacing: CGFloat = 8
    private let padding: CGFloat = 10

    var body: some View {
        Group {
            if chrome.isMinimized {
                minimizedPill
            } else {
                expandedStrip
            }
        }
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: chrome.isMinimized)
    }

    // MARK: - Minimized pill

    private var minimizedPill: some View {
        Button {
            chrome.expand()
        } label: {
            HStack(spacing: 8) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: "camera.viewfinder")
                        .font(.system(size: 13, weight: .semibold))
                    if recorder.isRecording {
                        Circle()
                            .fill(Color.red)
                            .frame(width: 7, height: 7)
                            .offset(x: 4, y: -3)
                    }
                }
                Text("Sticky")
                    .font(.system(size: 12, weight: .bold))
                    .lineLimit(1)
                if !store.items.isEmpty {
                    Text("\(store.items.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.35, green: 0.3, blue: 0.85))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.55)))
                }
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.45))
            }
            .foregroundStyle(Color.black.opacity(0.78))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GlassStyle.pillBackground())
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Expand sticky strip")
        .padding(3)
    }

    // MARK: - Expanded strip

    private var expandedStrip: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Text("Sticky")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.72))
                    Spacer(minLength: 0)
                    if !store.items.isEmpty {
                        Button(action: onClearAll) {
                            Image(systemName: "trash")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Color.black.opacity(0.55))
                        }
                        .buttonStyle(.plain)
                        .help("Clear tiles")
                    }
                    Button {
                        chrome.minimize()
                    } label: {
                        Image(systemName: "minus")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.black.opacity(0.65))
                            .frame(width: 24, height: 24)
                            .background(
                                Circle()
                                    .fill(Color.white.opacity(0.28))
                            )
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(0.6), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("Minimize to floating pill")
                }

                glassButton(title: "Screenshot", systemImage: "camera.fill", prominent: true, action: onScreenshot)
                    .help("Full screen · or press A then drag a box")

                glassButton(
                    title: recorder.isRecording
                        ? "Stop \(Self.fmt(recorder.recordingDuration))"
                        : "Record",
                    systemImage: recorder.isRecording ? "stop.fill" : "record.circle",
                    prominent: false,
                    destructive: recorder.isRecording,
                    action: onToggleRecord
                )
                .help("Full screen record · or press S then drag a box")

                HStack(spacing: 6) {
                    miniGlassButton("A region", systemImage: "viewfinder") { onRegionShot() }
                    miniGlassButton("S region", systemImage: "record.circle") { onRegionRec() }
                }

                if recorder.isRecording {
                    HStack(spacing: 6) {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                        Text("Recording…")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        Spacer()
                    }
                }

                if !perms.screenRecordingGranted {
                    Button(action: onSetup) {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Grant Screen Recording")
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.12))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
                            )
                    )
                }

                Text("A drag · S drag · ⌃⌥Space")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Color.black.opacity(0.45))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(padding)

            if !store.items.isEmpty {
                Divider().opacity(0.2)
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: spacing) {
                        ForEach(Array(store.items.enumerated()), id: \.element.id) { index, item in
                            StickyTileCard(
                                item: item,
                                width: settings.tileWidth,
                                stackIndex: index,
                                total: store.items.count,
                                onSingleClick: { onSingleClick(item) },
                                onDoubleClick: { onDoubleClick(item) },
                                onDismiss: { onDismiss(item) }
                            )
                        }
                    }
                    .padding(.horizontal, padding)
                    .padding(.vertical, 8)
                }
            } else {
                Text("Captures appear here.\nA = box shot · S = box rec")
                    .font(.caption)
                    .foregroundStyle(Color.black.opacity(0.48))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(12)
            }

            Spacer(minLength: 0)
        }
        .frame(width: settings.tileWidth + padding * 2 + 16)
        .background(GlassStyle.panelBackground(corner: GlassStyle.corner))
        .clipShape(RoundedRectangle(cornerRadius: GlassStyle.corner, style: .continuous))
    }

    private func glassButton(
        title: String,
        systemImage: String,
        prominent: Bool,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundStyle(prominent || destructive ? Color.white : Color.black.opacity(0.82))
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            destructive
                                ? AnyShapeStyle(Color.red.opacity(0.82))
                                : prominent
                                    ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.42, green: 0.48, blue: 1), Color(red: 0.55, green: 0.4, blue: 1)], startPoint: .leading, endPoint: .trailing))
                                    : AnyShapeStyle(Color.white.opacity(0.28))
                        )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(prominent ? 0.12 : 0.05), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func miniGlassButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                Text(title).font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Color.black.opacity(0.78))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(Color.white.opacity(0.22))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
