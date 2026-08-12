import SwiftUI
import AppKit

/// Always-visible left-edge HUD: capture buttons + sticky tiles.
/// Works without Accessibility / hotkeys — click the buttons.
struct ControlStripView: View {
    @ObservedObject var store: TileStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var perms: PermissionsManager

    var onScreenshot: () -> Void
    var onToggleRecord: () -> Void
    var onSingleClick: (CaptureItem) -> Void
    var onDoubleClick: (CaptureItem) -> Void
    var onDismiss: (CaptureItem) -> Void
    var onClearAll: () -> Void
    var onSetup: () -> Void

    private let spacing: CGFloat = 8
    private let padding: CGFloat = 10

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Always-visible action buttons
            VStack(spacing: 8) {
                Text("Sticky")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button(action: onScreenshot) {
                    Label("Screenshot", systemImage: "camera.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .help("Capture full screen")

                Button(action: onToggleRecord) {
                    Label(
                        recorder.isRecording
                            ? "Stop \(Self.fmt(recorder.recordingDuration))"
                            : "Record",
                        systemImage: recorder.isRecording ? "stop.fill" : "record.circle"
                    )
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                .tint(recorder.isRecording ? .red : nil)
                .help(recorder.isRecording ? "Stop recording" : "Start screen + system audio recording")

                if recorder.isRecording {
                    HStack(spacing: 6) {
                        Circle().fill(Color.red).frame(width: 8, height: 8)
                        Text("Recording…")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.red)
                        Spacer()
                    }
                }

                // Only nag about Screen Recording — Accessibility is optional (Carbon hotkeys work without it)
                if !perms.screenRecordingGranted {
                    Button(action: onSetup) {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Text("Grant Screen Recording")
                                .font(.caption.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                HStack {
                    Text("⌃⌥Space · ⌃⌥↑ rec")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(.tertiary)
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
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
            )
            .padding(.horizontal, 4)
            .padding(.top, 4)

            // Tiles
            if !store.items.isEmpty {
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
                Text("Captures appear here.\nDrag tiles into any app.")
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
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }

    private static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
