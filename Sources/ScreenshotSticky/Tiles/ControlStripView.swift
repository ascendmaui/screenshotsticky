import SwiftUI
import AppKit

/// Always-visible left-edge HUD: frosted glass, black border, rounded corners.
struct ControlStripView: View {
    @ObservedObject var store: TileStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var perms: PermissionsManager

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
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 8) {
                Text("Sticky")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.primary.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)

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
                                    .strokeBorder(Color.black, lineWidth: 1)
                            )
                    )
                }

                HStack {
                    Text("A drag · S drag · ⌃⌥Space")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if !store.items.isEmpty {
                        Button(action: onClearAll) {
                            Image(systemName: "trash")
                                .font(.system(size: 10))
                        }
                        .buttonStyle(.plain)
                        .help("Clear tiles")
                    }
                }
            }
            .padding(padding)

            if !store.items.isEmpty {
                Divider().background(Color.black.opacity(0.4))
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
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(12)
            }

            Spacer(minLength: 0)
        }
        .frame(width: settings.tileWidth + padding * 2 + 16)
        .background(
            GlassBackgroundNSView(corner: GlassStyle.corner)
        )
        .clipShape(RoundedRectangle(cornerRadius: GlassStyle.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: GlassStyle.corner, style: .continuous)
                .strokeBorder(Color.black, lineWidth: GlassStyle.borderWidth)
        )
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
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
                .foregroundStyle(prominent || destructive ? Color.white : Color.primary)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(destructive ? Color.red.opacity(0.85) : prominent ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.1))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.black, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func miniGlassButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: systemImage)
                Text(title).font(.system(size: 9, weight: .semibold))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(Color.black, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
    }

    private static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
