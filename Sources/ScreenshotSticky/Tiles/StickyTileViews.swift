import SwiftUI
import AppKit
import AVFoundation
import UniformTypeIdentifiers

// MARK: - Tile strip (left edge)

struct TileStripView: View {
    @ObservedObject var store: TileStore
    @ObservedObject var settings: AppSettings
    @ObservedObject var recorder: ScreenRecorder

    var onSingleClick: (CaptureItem) -> Void
    var onDoubleClick: (CaptureItem) -> Void
    var onDismiss: (CaptureItem) -> Void
    var onClearAll: () -> Void

    private let spacing: CGFloat = 10
    private let padding: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: spacing) {
                    if recorder.isRecording {
                        RecordingBadge(duration: recorder.recordingDuration)
                    }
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
        .frame(width: settings.tileWidth + padding * 2 + 8)
        .background(
            VisualEffectView(material: .hudWindow, blendingMode: .behindWindow)
                .opacity(store.items.isEmpty && !recorder.isRecording ? 0 : 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.stack.fill")
                .font(.system(size: 11, weight: .semibold))
            Text("Captures")
                .font(.system(size: 11, weight: .semibold))
            Spacer()
            if !store.items.isEmpty {
                Button(action: onClearAll) {
                    Image(systemName: "trash")
                        .font(.system(size: 10, weight: .medium))
                }
                .buttonStyle(.plain)
                .help("Clear all tiles")
            }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, padding)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .opacity(store.items.isEmpty && !recorder.isRecording ? 0 : 1)
    }
}

struct RecordingBadge: View {
    let duration: TimeInterval

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(Color.red)
                .frame(width: 8, height: 8)
                .overlay(
                    Circle()
                        .fill(Color.red.opacity(0.4))
                        .scaleEffect(1.8)
                        .opacity(0.6)
                )
            VStack(alignment: .leading, spacing: 2) {
                Text("Recording")
                    .font(.system(size: 11, weight: .semibold))
                Text(Self.format(duration))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.red.opacity(0.15))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.red.opacity(0.35), lineWidth: 1)
                )
        )
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t)
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

struct StickyTileCard: View {
    let item: CaptureItem
    let width: CGFloat
    let stackIndex: Int
    let total: Int
    var onSingleClick: () -> Void
    var onDoubleClick: () -> Void
    var onDismiss: () -> Void

    @State private var isHovering = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                ZStack {
                    if let thumb = item.thumbnail {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color.gray.opacity(0.25))
                        Image(systemName: item.kind == .video ? "video.fill" : "photo")
                            .foregroundStyle(.secondary)
                    }
                    // Transparent drag layer (AppKit) for reliable cross-app DnD.
                    // Must sit above the image and fill the tile so it owns the mouse
                    // (floating panel uses isMovableByWindowBackground).
                    FileDragSource(
                        fileURL: item.fileURL,
                        kind: item.kind,
                        onClick: onSingleClick,
                        onDoubleClick: onDoubleClick
                    )
                    .frame(width: width, height: width * 0.65)
                    .contentShape(Rectangle())
                    .allowsHitTesting(true)
                }
                .frame(width: width, height: width * 0.65)
                .contentShape(Rectangle())
                .clipped()

                HStack(spacing: 4) {
                    Image(systemName: item.kind == .video ? "video.fill" : "camera.fill")
                        .font(.system(size: 9))
                    Text(item.kind == .video ? "Video" : "Shot")
                        .font(.system(size: 10, weight: .medium))
                    Spacer()
                    Image(systemName: "hand.draw")
                        .font(.system(size: 8))
                        .foregroundStyle(.secondary)
                        .opacity(isHovering ? 1 : 0.35)
                    if total > 6 && stackIndex == 0 {
                        Text("×\(total)")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.25)))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(.ultraThinMaterial)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { onDoubleClick() }
                .onTapGesture(count: 1) { onSingleClick() }
            }
            .frame(width: width)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.white.opacity(0.28))
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.7), lineWidth: 1)
            )
            .shadow(color: Color.purple.opacity(0.18), radius: isHovering ? 14 : 10, y: 5)
            .scaleEffect(isHovering ? 1.02 : 1.0)
            .animation(.easeOut(duration: 0.12), value: isHovering)

            if isHovering {
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.55))
                        .font(.system(size: 16))
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
            }
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Quick Look") { onSingleClick() }
            Button("Edit…") { onDoubleClick() }
            Divider()
            Button("Reveal in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
            }
            Button("Copy to Clipboard") {
                copyToClipboard(item)
            }
            Divider()
            Button("Remove Tile", role: .destructive) { onDismiss() }
        }
        .help("Drag into any app or Studio · Click preview · Double-click edit")
    }

    private func copyToClipboard(_ item: CaptureItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if item.kind == .screenshot, let img = NSImage(contentsOf: item.fileURL) {
            pb.writeObjects([img])
        } else {
            pb.writeObjects([item.fileURL as NSURL])
        }
    }
}

// MARK: - Visual effect

struct VisualEffectView: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = blendingMode
        // Floating strip is rarely key; keep blur active
        v.state = .active
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = .active
    }
}

// MARK: - Quick Look preview

struct QuickPreviewView: View {
    let item: CaptureItem
    var onClose: () -> Void
    var onEdit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(item.displayName)
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                Button("Edit") { onEdit() }
                    .keyboardShortcut("e", modifiers: .command)
                Button("Close") { onClose() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding()

            Group {
                if item.kind == .screenshot {
                    if let img = NSImage(contentsOf: item.fileURL) {
                        Image(nsImage: img)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else {
                        Text("Could not load image")
                    }
                } else {
                    SafeVideoPlayerView(player: AVPlayer(url: item.fileURL))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal)
            .padding(.bottom)
        }
        .frame(minWidth: 640, minHeight: 420)
        .background(VisualEffectView(material: .sidebar, blendingMode: .behindWindow))
    }
}
