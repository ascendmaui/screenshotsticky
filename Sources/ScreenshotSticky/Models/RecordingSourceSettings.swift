import Foundation
import ScreenshotStickyCore

/// Shared observable wrapper around persisted `RecordingSourceSelection`.
/// Saves automatically to `UserDefaults` on every change.
@MainActor
final class RecordingSourceSettings: ObservableObject {
    static let shared = RecordingSourceSettings()

    private let store: RecordingSourceStore

    @Published var selection: RecordingSourceSelection {
        didSet {
            if selection != oldValue {
                store.save(selection)
            }
        }
    }

    init(store: RecordingSourceStore = RecordingSourceStore(defaults: .standard)) {
        self.store = store
        self.selection = store.load()
    }

    func isEnabled(_ id: RecordingSourceID) -> Bool {
        selection.isEnabled(id)
    }

    func setEnabled(_ enabled: Bool, for id: RecordingSourceID) {
        var next = selection
        next.setEnabled(enabled, for: id)
        selection = next
    }

    func plan(available: [AudioSourceDescriptor]) -> RecordingPlan {
        selection.plan(available: available)
    }
}
