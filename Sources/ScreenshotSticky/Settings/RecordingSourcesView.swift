import AVFoundation
import ScreenshotStickyCore
import SwiftUI

/// Settings section allowing per-source toggles for Screen, System Audio,
/// default Microphone, and every connected audio input device.
struct RecordingSourcesSection: View {
    @ObservedObject private var sourceSettings = RecordingSourceSettings.shared
    @ObservedObject private var catalog = AudioSourceCatalog.shared
    @ObservedObject private var permissions = PermissionsManager.shared

    @State private var micStatus: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)

    var body: some View {
        let plan = sourceSettings.plan(available: catalog.sources)

        Section("Recording Sources") {
            Toggle(isOn: binding(for: .screen)) {
                Label("Screen", systemImage: "display")
                    .foregroundStyle(GlassStyle.ink)
            }

            Toggle(isOn: binding(for: .systemAudio)) {
                Label("System Audio", systemImage: "speaker.wave.2.fill")
                    .foregroundStyle(GlassStyle.ink)
            }

            if let mic = catalog.defaultMicrophone {
                Toggle(isOn: binding(for: .microphone)) {
                    Label("Microphone — \(mic.displayName)", systemImage: "mic.fill")
                        .foregroundStyle(GlassStyle.ink)
                }
            } else {
                HStack(spacing: 8) {
                    Label("Microphone — No input detected", systemImage: "mic.slash")
                        .foregroundStyle(GlassStyle.muted)
                    Spacer()
                }
            }

            ForEach(catalog.otherDevices) { device in
                Toggle(isOn: binding(for: device.id)) {
                    Label(device.displayName, systemImage: "waveform")
                        .foregroundStyle(GlassStyle.ink)
                }
            }

            statusPill(for: plan)

            permissionRow(
                ok: permissions.screenRecordingGranted,
                title: "Screen Recording",
                detail: permissions.screenRecordingGranted ? "Allowed" : "Required for screen & system audio"
            ) {
                Button("Open Settings…") {
                    permissions.openScreenRecordingSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            microphonePermissionRow
        }
        .onAppear {
            catalog.refresh()
            permissions.refresh()
            refreshMicStatus()
        }
    }

    private func binding(for id: RecordingSourceID) -> Binding<Bool> {
        Binding(
            get: { sourceSettings.isEnabled(id) },
            set: { sourceSettings.setEnabled($0, for: id) }
        )
    }

    private func statusPill(for plan: RecordingPlan) -> some View {
        HStack(spacing: 8) {
            Image(systemName: statusIcon(for: plan))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(plan.isEmpty ? Color.orange : GlassStyle.lilac)
            Text(plan.statusCaption)
                .font(.caption.weight(.medium))
                .foregroundStyle(plan.isEmpty ? Color.orange : GlassStyle.ink)
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    plan.isEmpty
                        ? AnyShapeStyle(Color.orange.opacity(0.12))
                        : AnyShapeStyle(GlassStyle.chipFill(GlassStyle.lilacSoft))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    plan.isEmpty ? Color.orange.opacity(0.35) : GlassStyle.softBorder,
                    lineWidth: 1
                )
        )
    }

    private func statusIcon(for plan: RecordingPlan) -> String {
        if plan.isEmpty { return "exclamationmark.triangle.fill" }
        if plan.isVideoOnly { return "video.fill" }
        if plan.isAudioOnly { return "waveform.circle.fill" }
        return "record.circle.fill"
    }

    @ViewBuilder
    private var microphonePermissionRow: some View {
        switch micStatus {
        case .authorized:
            permissionRow(ok: true, title: "Microphone", detail: "Allowed") {
                EmptyView()
            }
        case .notDetermined:
            permissionRow(ok: false, title: "Microphone", detail: "Not requested") {
                Button("Request Access") {
                    Task {
                        _ = await AVCaptureDevice.requestAccess(for: .audio)
                        refreshMicStatus()
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        case .denied, .restricted:
            permissionRow(ok: false, title: "Microphone", detail: "Denied in System Settings") {
                Button("Open Privacy…") {
                    permissions.openMicrophoneSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        @unknown default:
            permissionRow(ok: false, title: "Microphone", detail: "Unknown") {
                Button("Open Privacy…") {
                    permissions.openMicrophoneSettings()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func permissionRow<Trailing: View>(
        ok: Bool,
        title: String,
        detail: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout)
                    .foregroundStyle(GlassStyle.ink)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(GlassStyle.muted)
            }
            Spacer()
            trailing()
        }
    }

    private func refreshMicStatus() {
        micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    }
}
