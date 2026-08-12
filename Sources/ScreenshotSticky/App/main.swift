import AppKit

// Entry point kept off the main actor; AppDelegate methods hop to MainActor as needed.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
