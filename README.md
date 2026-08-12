# ScreenshotSticky

**Website:** [screenshotsticky.vercel.app](https://screenshotsticky.vercel.app)


Fast **screenshots** and **screen recordings** for macOS that pin as always-on-top sticky tiles on the left edge of your screen — drag them into Slack, Mail, Finder, or open them to edit.

**Architecture:** Apple Silicon (`arm64`) — MacBook Pro M1 / M1 Max / M2 / M3 / M4, etc.

## Download (other Mac)

1. Open the latest **[Release](https://github.com/johnmatveyev-lab/ScreenshotSticky/releases/latest)**
2. Download **`ScreenshotSticky-macOS-arm64.zip`**
3. Unzip, then drag **`ScreenshotSticky.app`** into **Applications**
4. First open (Gatekeeper):
   - Right-click the app → **Open** → **Open**  
   - Or in Terminal:
     ```bash
     xattr -cr /Applications/ScreenshotSticky.app
     open /Applications/ScreenshotSticky.app
     ```
5. Grant **Screen & System Audio Recording** when asked  
   (System Settings → Privacy & Security → Screen & System Audio Recording → enable ScreenshotSticky)

## Features

- Full-screen high-quality PNG screenshots
- Screen recording with system audio (ScreenCaptureKit)
- Sticky tiles on the left: stack, drag-out, single-click preview, double-click edit
- Simple image editor (crop, pen, text, shapes)
- Simple video editor (trim, split, append, text overlay)
- Menu bar + Dock icons
- Custom save folders and rebindable shortcuts

## Default shortcuts

| Action | Shortcut |
|--------|----------|
| Screenshot | `⌃⌥ Space` (Control + Option + Space) |
| Toggle recording | `⌃⌥ ↑` |
| Hold to record | Hold `⌃⌥ ↓` (release to stop) |

Also accepted: `⌃⇧` + the same keys. Change bindings in **Settings → Shortcuts**.

> Note: Hardware `Fn` key combos are not available to third-party apps on modern macOS.

## Build from source

Requires macOS 14+ and Apple Command Line Tools (or Xcode).

```bash
git clone https://github.com/johnmatveyev-lab/ScreenshotSticky.git
cd ScreenshotSticky
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open dist/ScreenshotSticky.app
# also installs to /Applications/ScreenshotSticky.app
```

## Permissions

| Permission | Required? | Why |
|------------|-----------|-----|
| **Screen & System Audio Recording** | Yes | Screenshots + video |
| Accessibility | Optional | Extra global key monitoring (Carbon hotkeys work without it) |
| Input Monitoring | Optional | CGEvent taps |

If capture fails after an update: toggle the app **off → on** in Screen Recording settings, quit, and reopen.

## Layout

```
ScreenshotSticky/
├── Package.swift
├── Sources/ScreenshotSticky/   # App source
├── Resources/                  # Info.plist, icons
├── scripts/build-app.sh        # Release build → .app
└── releases/                   # Local zip packaging
```

## License

MIT — use freely on your machines.
