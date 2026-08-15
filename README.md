# ScreenshotSticky

**Website:** [screenshotsticky.vercel.app](https://screenshotsticky.vercel.app)


Fast **screenshots** and **screen recordings** for macOS that pin as always-on-top sticky tiles on the left edge of your screen — drag them into Slack, Mail, Finder, or open them to edit.

**Requirements:** macOS 14+ · Apple Silicon (`arm64`) only — MacBook Pro M1 / M1 Max / M2 / M3 / M4, etc.

## Download (other Mac)

1. Open the latest **[Release](https://github.com/johnmatveyev-lab/ScreenshotSticky/releases/latest)**
2. Download **`ScreenshotSticky-macOS-arm64.zip`**
3. Unzip, then drag **`ScreenshotSticky.app`** into **Applications**
4. First open (Gatekeeper): right-click the app → **Open** → **Open**
5. Grant **Screen & System Audio Recording** when asked  
   (System Settings → Privacy & Security → Screen & System Audio Recording → enable ScreenshotSticky)

If macOS still blocks the app after a non-notarized or ad-hoc build, clear quarantine as a fallback:

```bash
xattr -cr /Applications/ScreenshotSticky.app
open /Applications/ScreenshotSticky.app
```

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

Requires macOS 14+ (Apple Silicon) and Apple Command Line Tools (or Xcode).

```bash
git clone https://github.com/johnmatveyev-lab/ScreenshotSticky.git
cd ScreenshotSticky
chmod +x scripts/build-app.sh
./scripts/build-app.sh
open dist/ScreenshotSticky.app
# also installs to /Applications/ScreenshotSticky.app
```

Optional Developer ID sign (local):

```bash
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" ./scripts/build-app.sh
```

## Release / notarization

Distribution builds are intended for **Developer ID + notarization** (outside the Mac App Store). CI lives in [`.github/workflows/release.yml`](.github/workflows/release.yml):

- Trigger: push tag `v*` or **Actions → Release → Run workflow**
- `workflow_dispatch` defaults to **dry_run** (ad-hoc build, skip notarize) so the workflow is usable before Apple secrets exist
- Tag pushes stamp `CFBundleShortVersionString` from the tag and `CFBundleVersion` from the Actions run number (avoids plist drift)

**GitHub Actions secrets** (for a real notarized release):

| Secret | Purpose |
|--------|---------|
| `APPLE_DEVELOPER_ID_CERT_P12` | Base64-encoded Developer ID Application `.p12` |
| `APPLE_DEVELOPER_ID_CERT_PASSWORD` | Password for that `.p12` |
| `APPLE_TEAM_ID` | 10-character Team ID |
| `APPLE_SIGN_IDENTITY` | Optional full identity string override |
| `APPLE_NOTARY_KEY` | Base64-encoded App Store Connect API `.p8` |
| `APPLE_NOTARY_KEY_ID` | API key ID |
| `APPLE_NOTARY_ISSUER` | Issuer UUID |
| *or* `APPLE_ID` + `APPLE_APP_SPECIFIC_PASSWORD` | Alternate notarytool auth |

Local notarize after a Developer ID build:

```bash
INSTALL_TO_APPLICATIONS=0 SIGN_IDENTITY="Developer ID Application: …" ./scripts/build-app.sh
# export APPLE_TEAM_ID and notary credentials (see scripts/notarize.sh header)
./scripts/notarize.sh
# → dist/ScreenshotSticky-macOS-arm64.zip
```

`scripts/notarize.sh` exits with a clear message if secrets are missing; it does not invent credentials.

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
├── Resources/                  # Info.plist, icons, entitlements
├── scripts/build-app.sh        # Release build → .app (+ optional Developer ID)
├── scripts/notarize.sh         # notarytool submit → staple → zip
└── .github/workflows/release.yml
```

## License

MIT — use freely on your machines.


## Windows

See [`windows/README.md`](windows/README.md). Build installers with:

```bash
./scripts/package-windows.sh
# or on Windows / CI:
cd windows && npm install && npm run dist:ci
```

## Tests

```bash
./scripts/run-tests.sh          # macOS Core (requires Xcode)
cd windows && npm test          # Windows pure core
```

## Packaging

```bash
./scripts/package-macos.sh      # dist/ScreenshotSticky-macOS-arm64.zip
./scripts/package-windows.sh    # Windows NSIS/portable when tooling allows
```
