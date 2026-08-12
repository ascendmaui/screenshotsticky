import SwiftUI
import AppKit

/// Always-visible left-edge HUD: frosted glass, Screenshot / Record, A·S capture.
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
    private let padding: CGFloat = 12

    private var latestItem: CaptureItem? { store.items.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(nsImage: AppIcons.applicationIcon())
                        .resizable()
                        .frame(width: 18, height: 18)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    Text("ScreenshotSticky")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }

                captureButton(
                    title: "Screenshot",
                    systemImage: "camera.fill",
                    key: "A",
                    gradient: StudioTheme.shotGradient,
                    action: onRegionShot
                )
                .help("Press A, then drag a box")

                captureButton(
                    title: recorder.isRecording
                        ? "Stop \(Self.fmt(recorder.recordingDuration))"
                        : "Record",
                    systemImage: recorder.isRecording ? "stop.fill" : "video.fill",
                    key: "S",
                    gradient: recorder.isRecording ? StudioTheme.stopGradient : StudioTheme.recGradient,
                    action: onRegionRec
                )
                .help("Press S, then drag a box")

                HStack(spacing: 10) {
                    miniKey("A", action: onRegionShot)
                    Text("/")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    miniKey("S", action: onRegionRec)
                }
                .frame(maxWidth: .infinity)

                Text("Drag to capture.")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)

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
                        .padding(.vertical, 7)
                    }
                    .buttonStyle(.plain)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                            )
                    )
                }

                previewCard

                HStack {
                    Button(action: onScreenshot) {
                        Image(systemName: "display")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help("Full-screen screenshot")
                    Button(action: onToggleRecord) {
                        Image(systemName: recorder.isRecording ? "stop.circle" : "record.circle")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .help("Full-screen record")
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
                .foregroundStyle(.secondary)
            }
            .padding(padding)

            if !store.items.isEmpty {
                Divider().overlay(Color.white.opacity(0.35))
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
            }
        }
        .frame(width: GlassStyle.stripWidth)
        .background(GlassBackgroundNSView(corner: GlassStyle.corner))
        .clipShape(RoundedRectangle(cornerRadius: GlassStyle.corner, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: GlassStyle.corner, style: .continuous)
                .strokeBorder(GlassStyle.edgeGradient, lineWidth: GlassStyle.borderWidth)
        )
        .shadow(color: .black.opacity(0.18), radius: 22, y: 10)
    }

    private var previewCard: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let thumb = latestItem?.thumbnail {
                    Image(nsImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    LinearGradient(
                        colors: [
                            Color(red: 0.95, green: 0.78, blue: 0.66),
                            Color(red: 0.48, green: 0.62, blue: 0.78)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                }
            }
            .frame(height: 92)
            .frame(maxWidth: .infinity)
            .clipped()

            Text(latestItem == nil ? "286 × 164" : sizeLabel(latestItem))
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .padding(6)
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.5), lineWidth: 1)
        )
        .onTapGesture {
            if let latestItem { onSingleClick(latestItem) }
        }
    }

    private func captureButton(
        title: String,
        systemImage: String,
        key: String,
        gradient: LinearGradient,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                Spacer(minLength: 0)
                Text(key)
                    .font(.system(size: 11, weight: .bold))
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.white.opacity(0.28))
                    )
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(gradient)
            )
            .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        }
        .buttonStyle(.plain)
    }

    private func miniKey(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 36, height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.white.opacity(0.72))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.9), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func sizeLabel(_ item: CaptureItem?) -> String {
        guard let item, let thumb = item.thumbnail else { return "286 × 164" }
        return "\(Int(thumb.size.width)) × \(Int(thumb.size.height))"
    }

    private static func fmt(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
