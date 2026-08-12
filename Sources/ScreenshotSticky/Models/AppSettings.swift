import Foundation
import AppKit
import Carbon.HIToolbox

/// Serializable hotkey definition.
struct HotkeyBinding: Codable, Equatable, Hashable {
    var keyCode: UInt16
    var modifiers: UInt // NSEvent.ModifierFlags raw value bits we care about
    var usesFn: Bool

    static let empty = HotkeyBinding(keyCode: 0, modifiers: 0, usesFn: false)

    func matches(event: NSEvent) -> Bool {
        guard event.keyCode == keyCode else { return false }
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        let expected = NSEvent.ModifierFlags(rawValue: modifiers).intersection([.command, .option, .control, .shift, .function])

        // Fn is special: on many keyboards it appears as .function
        if usesFn {
            // Require function flag when configured for Fn combos
            let fnOK = flags.contains(.function) || event.modifierFlags.contains(.function)
            let otherFlags = flags.subtracting(.function)
            let expectedOther = expected.subtracting(.function)
            return fnOK && otherFlags == expectedOther
        }
        return flags == expected
    }

    var displayString: String {
        var parts: [String] = []
        let flags = NSEvent.ModifierFlags(rawValue: modifiers)
        if usesFn || flags.contains(.function) { parts.append("Fn") }
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined(separator: " + ")
    }

    static func keyName(for keyCode: UInt16) -> String {
        switch Int(keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "Return"
        case kVK_Escape: return "Esc"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_ANSI_A: return "A"
        case kVK_ANSI_B: return "B"
        case kVK_ANSI_C: return "C"
        case kVK_ANSI_D: return "D"
        case kVK_ANSI_E: return "E"
        case kVK_ANSI_F: return "F"
        case kVK_ANSI_G: return "G"
        case kVK_ANSI_H: return "H"
        case kVK_ANSI_I: return "I"
        case kVK_ANSI_J: return "J"
        case kVK_ANSI_K: return "K"
        case kVK_ANSI_L: return "L"
        case kVK_ANSI_M: return "M"
        case kVK_ANSI_N: return "N"
        case kVK_ANSI_O: return "O"
        case kVK_ANSI_P: return "P"
        case kVK_ANSI_Q: return "Q"
        case kVK_ANSI_R: return "R"
        case kVK_ANSI_S: return "S"
        case kVK_ANSI_T: return "T"
        case kVK_ANSI_U: return "U"
        case kVK_ANSI_V: return "V"
        case kVK_ANSI_W: return "W"
        case kVK_ANSI_X: return "X"
        case kVK_ANSI_Y: return "Y"
        case kVK_ANSI_Z: return "Z"
        case kVK_ANSI_0: return "0"
        case kVK_ANSI_1: return "1"
        case kVK_ANSI_2: return "2"
        case kVK_ANSI_3: return "3"
        case kVK_ANSI_4: return "4"
        case kVK_ANSI_5: return "5"
        case kVK_ANSI_6: return "6"
        case kVK_ANSI_7: return "7"
        case kVK_ANSI_8: return "8"
        case kVK_ANSI_9: return "9"
        case kVK_F1: return "F1"
        case kVK_F2: return "F2"
        case kVK_F3: return "F3"
        case kVK_F4: return "F4"
        case kVK_F5: return "F5"
        case kVK_F6: return "F6"
        case kVK_F7: return "F7"
        case kVK_F8: return "F8"
        case kVK_F9: return "F9"
        case kVK_F10: return "F10"
        case kVK_F11: return "F11"
        case kVK_F12: return "F12"
        default: return "Key(\(keyCode))"
        }
    }

    static func from(event: NSEvent, forceFn: Bool = false) -> HotkeyBinding {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
        let usesFn = forceFn || flags.contains(.function)
        return HotkeyBinding(
            keyCode: event.keyCode,
            modifiers: flags.rawValue,
            usesFn: usesFn
        )
    }
}

enum HotkeyAction: String, CaseIterable, Identifiable, Codable {
    case screenshot
    case recordHold
    case recordToggle

    var id: String { rawValue }

    var title: String {
        switch self {
        case .screenshot: return "Take Screenshot"
        case .recordHold: return "Hold to Record"
        case .recordToggle: return "Toggle Recording"
        }
    }

    var help: String {
        switch self {
        case .screenshot: return "Capture the full screen and pin a sticky tile"
        case .recordHold: return "Press and hold to record; release to stop"
        case .recordToggle: return "Press once to start, again to stop"
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard
    private enum Keys {
        static let screenshotDir = "screenshotDirectory"
        static let videoDir = "videoDirectory"
        static let hotkeys = "hotkeyBindings"
        static let maxVisibleTiles = "maxVisibleTiles"
        static let tileWidth = "tileWidth"
        static let launchAtLogin = "launchAtLogin"
        static let settingsVersion = "settingsVersion"
        static let didShowOnboarding = "didShowOnboarding"
    }

    /// Bump when defaults must override stored preferences.
    private static let currentSettingsVersion = 2

    @Published var didShowOnboarding: Bool {
        didSet { defaults.set(didShowOnboarding, forKey: Keys.didShowOnboarding) }
    }

    @Published var screenshotDirectory: URL {
        didSet { defaults.set(screenshotDirectory.path, forKey: Keys.screenshotDir) }
    }

    @Published var videoDirectory: URL {
        didSet { defaults.set(videoDirectory.path, forKey: Keys.videoDir) }
    }

    @Published var hotkeys: [HotkeyAction: HotkeyBinding] {
        didSet { saveHotkeys() }
    }

    @Published var maxVisibleTiles: Int {
        didSet { defaults.set(maxVisibleTiles, forKey: Keys.maxVisibleTiles) }
    }

    @Published var tileWidth: CGFloat {
        didSet { defaults.set(Double(tileWidth), forKey: Keys.tileWidth) }
    }

    private init() {
        let pictures = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures")
        let defaultShot = pictures.appendingPathComponent("ScreenshotSticky/Screenshots", isDirectory: true)
        let defaultVid = pictures.appendingPathComponent("ScreenshotSticky/Recordings", isDirectory: true)

        if let path = defaults.string(forKey: Keys.screenshotDir), !path.isEmpty {
            screenshotDirectory = URL(fileURLWithPath: path)
        } else {
            screenshotDirectory = defaultShot
        }

        if let path = defaults.string(forKey: Keys.videoDir), !path.isEmpty {
            videoDirectory = URL(fileURLWithPath: path)
        } else {
            videoDirectory = defaultVid
        }

        maxVisibleTiles = defaults.object(forKey: Keys.maxVisibleTiles) as? Int ?? 8
        tileWidth = CGFloat(defaults.double(forKey: Keys.tileWidth).nonZero ?? 140)
        didShowOnboarding = defaults.bool(forKey: Keys.didShowOnboarding)

        // Reliable defaults: Control+Option + key (macOS apps cannot use Fn reliably).
        // HotkeyManager also accepts Control+Shift + same key as a second fallback.
        hotkeys = Self.defaultHotkeys()

        let version = defaults.integer(forKey: Keys.settingsVersion)
        if version >= Self.currentSettingsVersion,
           let data = defaults.data(forKey: Keys.hotkeys),
           let decoded = try? JSONDecoder().decode([String: HotkeyBinding].self, from: data) {
            for (key, value) in decoded {
                if let action = HotkeyAction(rawValue: key) {
                    hotkeys[action] = value
                }
            }
        } else {
            // Force new working defaults over previous Fn-only bindings
            hotkeys = Self.defaultHotkeys()
            defaults.set(Self.currentSettingsVersion, forKey: Keys.settingsVersion)
            saveHotkeys()
        }

        ensureDirectories()
    }

    static func defaultHotkeys() -> [HotkeyAction: HotkeyBinding] {
        // Control+Option chords register cleanly via Carbon + event tap on all Macs.
        // (Fn is hardware-level and is not available to third-party apps on modern macOS.)
        let co = NSEvent.ModifierFlags.control.union(.option).rawValue
        return [
            .screenshot: HotkeyBinding(keyCode: UInt16(kVK_Space), modifiers: co, usesFn: false),
            .recordHold: HotkeyBinding(keyCode: UInt16(kVK_DownArrow), modifiers: co, usesFn: false),
            .recordToggle: HotkeyBinding(keyCode: UInt16(kVK_UpArrow), modifiers: co, usesFn: false)
        ]
    }

    func resetHotkeys() {
        hotkeys = Self.defaultHotkeys()
    }

    func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: screenshotDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: videoDirectory, withIntermediateDirectories: true)
    }

    private func saveHotkeys() {
        var map: [String: HotkeyBinding] = [:]
        for (k, v) in hotkeys { map[k.rawValue] = v }
        if let data = try? JSONEncoder().encode(map) {
            defaults.set(data, forKey: Keys.hotkeys)
        }
    }

    func binding(for action: HotkeyAction) -> HotkeyBinding {
        hotkeys[action] ?? Self.defaultHotkeys()[action]!
    }
}


private extension Double {
    var nonZero: Double? { self == 0 ? nil : self }
}
