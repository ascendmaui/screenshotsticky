import AVFoundation
import CoreAudio
import Foundation
import ScreenshotStickyCore

/// Live catalog of available audio sources: System Audio, the system default Microphone,
/// and all other connected audio input devices.
@MainActor
final class AudioSourceCatalog: ObservableObject {
    static let shared = AudioSourceCatalog()

    @Published private(set) var sources: [AudioSourceDescriptor] = []

    private var notificationObservers: [NSObjectProtocol] = []
    private var defaultInputListener: AudioObjectPropertyListenerBlock?
    private var devicesListener: AudioObjectPropertyListenerBlock?

    private init() {
        refresh()
        startMonitoring()
    }

    deinit {
        for obs in notificationObservers {
            NotificationCenter.default.removeObserver(obs)
        }
        let systemObj = AudioObjectID(kAudioObjectSystemObject)
        if let block = defaultInputListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultInputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObj, &addr, DispatchQueue.main, block)
        }
        if let block = devicesListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(systemObj, &addr, DispatchQueue.main, block)
        }
    }

    var defaultMicrophone: AudioSourceDescriptor? {
        sources.first { $0.id == .microphone }
    }

    var otherDevices: [AudioSourceDescriptor] {
        sources.filter { $0.kind == .device }
    }

    var defaultMicrophoneUID: String? {
        AVCaptureDevice.default(for: .audio)?.uniqueID
    }

    /// Resolves the live `AVCaptureDevice` for a microphone or device source ID.
    func captureDevice(for id: RecordingSourceID) -> AVCaptureDevice? {
        switch id {
        case .microphone:
            return AVCaptureDevice.default(for: .audio)
        case .device(let uid):
            if let direct = AVCaptureDevice(uniqueID: uid) {
                return direct
            }
            let discovery = AVCaptureDevice.DiscoverySession(
                deviceTypes: [.microphone, .external],
                mediaType: .audio,
                position: .unspecified
            )
            return discovery.devices.first { $0.uniqueID == uid }
        case .screen, .systemAudio:
            return nil
        }
    }

    /// Re-queries connected audio input devices and the current default input.
    func refresh() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        let defaultDevice = AVCaptureDevice.default(for: .audio)
        let defaultTuple = defaultDevice.map { (uid: $0.uniqueID, name: $0.localizedName) }
        let deviceTuples = discovery.devices.map { (uid: $0.uniqueID, name: $0.localizedName) }

        let next = AudioSourceDescriptor.buildCatalog(
            includeSystemAudio: true,
            defaultInput: defaultTuple,
            devices: deviceTuples
        )
        if next != sources {
            sources = next
        }
    }

    private func startMonitoring() {
        let nc = NotificationCenter.default
        let connected = nc.addObserver(
            forName: AVCaptureDevice.wasConnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        let disconnected = nc.addObserver(
            forName: AVCaptureDevice.wasDisconnectedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        notificationObservers = [connected, disconnected]

        let systemObj = AudioObjectID(kAudioObjectSystemObject)

        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemObj, &defaultAddr, DispatchQueue.main, defaultBlock) == noErr {
            defaultInputListener = defaultBlock
        }

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
        if AudioObjectAddPropertyListenerBlock(systemObj, &devicesAddr, DispatchQueue.main, devicesBlock) == noErr {
            devicesListener = devicesBlock
        }
    }
}
