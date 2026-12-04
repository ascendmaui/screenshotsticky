import Foundation

/// Identifies an individual recording source (screen, system audio, default microphone,
/// or a specific connected audio input device by UID).
public enum RecordingSourceID: RawRepresentable, Hashable, Codable, Sendable, Identifiable, CustomStringConvertible {
    case screen
    case systemAudio
    case microphone
    case device(String)

    private static let screenRaw = "screen"
    private static let systemAudioRaw = "audio.system"
    private static let microphoneRaw = "audio.mic"
    private static let devicePrefix = "audio.device:"

    public var id: String { rawValue }

    public var rawValue: String {
        switch self {
        case .screen:
            return Self.screenRaw
        case .systemAudio:
            return Self.systemAudioRaw
        case .microphone:
            return Self.microphoneRaw
        case .device(let uid):
            return Self.devicePrefix + uid
        }
    }

    public init?(rawValue: String) {
        switch rawValue {
        case Self.screenRaw:
            self = .screen
        case Self.systemAudioRaw:
            self = .systemAudio
        case Self.microphoneRaw:
            self = .microphone
        default:
            if rawValue.hasPrefix(Self.devicePrefix) {
                let uid = String(rawValue.dropFirst(Self.devicePrefix.count))
                guard !uid.isEmpty else { return nil }
                self = .device(uid)
            } else {
                return nil
            }
        }
    }

    public var deviceUID: String? {
        if case .device(let uid) = self {
            return uid
        }
        return nil
    }

    public var isAudio: Bool {
        self != .screen
    }

    public var description: String { rawValue }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = RecordingSourceID(rawValue: raw) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid RecordingSourceID: \(raw)"
            )
        }
        self = value
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Describes an available audio source that can be toggled on/off for recording.
public struct AudioSourceDescriptor: Identifiable, Hashable, Codable, Sendable {
    public enum Kind: String, Hashable, Codable, Sendable {
        case systemAudio
        case microphone
        case device
    }

    public let id: RecordingSourceID
    public let displayName: String
    public let kind: Kind
    public let isDefaultInput: Bool
    /// Underlying device uniqueID when known (for `.microphone` or `.device`).
    public let deviceUID: String?

    public init(
        id: RecordingSourceID,
        displayName: String,
        kind: Kind,
        isDefaultInput: Bool = false,
        deviceUID: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.isDefaultInput = isDefaultInput
        self.deviceUID = deviceUID ?? id.deviceUID
    }

    /// Human-readable track title written into the recording container.
    public var trackTitle: String {
        switch kind {
        case .systemAudio:
            return "System Audio"
        case .microphone:
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "Microphone" : "Microphone (\(trimmed))"
        case .device:
            return "Input: \(displayName)"
        }
    }

    /// Deduplicates a raw list of audio sources so the default input device is never
    /// listed twice (the `.microphone` entry represents it, excluding matching `.device` entries)
    /// and duplicate IDs are removed.
    public static func deduplicated(_ sources: [AudioSourceDescriptor]) -> [AudioSourceDescriptor] {
        let defaultMic = sources.first { $0.id == .microphone || $0.kind == .microphone }
        let defaultUID = defaultMic?.deviceUID

        var seenIDs = Set<RecordingSourceID>()
        var result: [AudioSourceDescriptor] = []

        for source in sources {
            guard !seenIDs.contains(source.id) else { continue }
            if source.kind == .device {
                if source.isDefaultInput {
                    continue
                }
                if let defaultUID, !defaultUID.isEmpty, source.deviceUID == defaultUID {
                    continue
                }
            }
            seenIDs.insert(source.id)
            result.append(source)
        }
        return result
    }

    /// Builds a normalized, deduplicated catalog list from raw system / device inputs.
    public static func buildCatalog(
        includeSystemAudio: Bool = true,
        defaultInput: (uid: String, name: String)?,
        devices: [(uid: String, name: String)]
    ) -> [AudioSourceDescriptor] {
        var list: [AudioSourceDescriptor] = []
        if includeSystemAudio {
            list.append(
                AudioSourceDescriptor(
                    id: .systemAudio,
                    displayName: "System Audio",
                    kind: .systemAudio,
                    isDefaultInput: false
                )
            )
        }
        if let defaultInput {
            list.append(
                AudioSourceDescriptor(
                    id: .microphone,
                    displayName: defaultInput.name,
                    kind: .microphone,
                    isDefaultInput: true,
                    deviceUID: defaultInput.uid
                )
            )
        }
        let sortedOthers = devices
            .filter { $0.uid != defaultInput?.uid }
            .sorted { lhs, rhs in
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.uid < rhs.uid
            }

        var seenUIDs = Set<String>()
        for dev in sortedOthers where !dev.uid.isEmpty {
            guard seenUIDs.insert(dev.uid).inserted else { continue }
            list.append(
                AudioSourceDescriptor(
                    id: .device(dev.uid),
                    displayName: dev.name,
                    kind: .device,
                    isDefaultInput: false,
                    deviceUID: dev.uid
                )
            )
        }
        return deduplicated(list)
    }
}

/// Planned audio track entry in a concrete `RecordingPlan`.
public struct AudioTrackPlan: Identifiable, Hashable, Codable, Sendable {
    public let id: RecordingSourceID
    public let title: String

    public init(id: RecordingSourceID, title: String) {
        self.id = id
        self.title = title
    }
}

/// Resolved recording plan produced by matching a `RecordingSourceSelection` against
/// currently available audio sources.
public struct RecordingPlan: Equatable, Hashable, Sendable {
    public let screen: Bool
    public let audioTracks: [AudioTrackPlan]

    public init(screen: Bool, audioTracks: [AudioTrackPlan]) {
        self.screen = screen
        self.audioTracks = audioTracks
    }

    public var isVideoOnly: Bool {
        screen && audioTracks.isEmpty
    }

    public var isAudioOnly: Bool {
        !screen && !audioTracks.isEmpty
    }

    public var isEmpty: Bool {
        !screen && audioTracks.isEmpty
    }

    /// Human-readable status caption describing the planned recording.
    public var statusCaption: String {
        if isEmpty {
            return "Nothing selected — enable at least one source"
        }
        if isVideoOnly {
            return "Video only — no audio"
        }
        if isAudioOnly {
            if audioTracks.count == 1 {
                return "Audio only"
            }
            return "Audio only (\(audioTracks.count) tracks)"
        }
        if audioTracks.count == 1 {
            return "Screen + 1 audio track"
        }
        return "Screen + \(audioTracks.count) audio tracks"
    }
}

/// Persisted user selection of recording sources.
/// Default matches legacy behavior: Screen ON, System Audio ON, everything else OFF.
public struct RecordingSourceSelection: Codable, Equatable, Hashable, Sendable {
    public var screenEnabled: Bool
    public var enabledIDs: Set<RecordingSourceID>

    public static let `default` = RecordingSourceSelection(
        screenEnabled: true,
        enabledIDs: [.systemAudio]
    )

    public init(screenEnabled: Bool = true, enabledIDs: Set<RecordingSourceID> = [.systemAudio]) {
        self.screenEnabled = screenEnabled
        self.enabledIDs = enabledIDs.subtracting([.screen])
    }

    public func isEnabled(_ id: RecordingSourceID) -> Bool {
        if id == .screen {
            return screenEnabled
        }
        return enabledIDs.contains(id)
    }

    public mutating func setEnabled(_ enabled: Bool, for id: RecordingSourceID) {
        if id == .screen {
            screenEnabled = enabled
        } else if enabled {
            enabledIDs.insert(id)
        } else {
            enabledIDs.remove(id)
        }
    }

    /// Builds a deterministic `RecordingPlan` against currently available audio sources.
    /// Unavailable sources are excluded from the plan without mutating `self`, so they
    /// remain remembered when reconnected.
    /// Ordering: System Audio, Microphone, then other devices sorted by display name.
    public func plan(available: [AudioSourceDescriptor]) -> RecordingPlan {
        let normalized = AudioSourceDescriptor.deduplicated(available)
        let active = normalized.filter { enabledIDs.contains($0.id) }

        let ordered = active.sorted { lhs, rhs in
            let lr = Self.sortRank(lhs.kind)
            let rr = Self.sortRank(rhs.kind)
            if lr != rr { return lr < rr }
            let nameCmp = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if nameCmp != .orderedSame { return nameCmp == .orderedAscending }
            return lhs.id.rawValue < rhs.id.rawValue
        }

        let tracks = ordered.map { AudioTrackPlan(id: $0.id, title: $0.trackTitle) }
        return RecordingPlan(screen: screenEnabled, audioTracks: tracks)
    }

    private static func sortRank(_ kind: AudioSourceDescriptor.Kind) -> Int {
        switch kind {
        case .systemAudio: return 0
        case .microphone: return 1
        case .device: return 2
        }
    }
}

/// Loads and persists `RecordingSourceSelection` as JSON in `UserDefaults`.
public final class RecordingSourceStore {
    public static let storageKey = "recordingSourceSelection.v1"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func load() -> RecordingSourceSelection {
        guard let data = defaults.data(forKey: Self.storageKey) else {
            return .default
        }
        guard let decoded = try? JSONDecoder().decode(RecordingSourceSelection.self, from: data) else {
            return .default
        }
        return RecordingSourceSelection(
            screenEnabled: decoded.screenEnabled,
            enabledIDs: decoded.enabledIDs
        )
    }

    public func save(_ selection: RecordingSourceSelection) {
        if let data = try? JSONEncoder().encode(selection) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
