# ScreenshotSticky

**Website:** [screenshotsticky.vercel.app](https://screenshotsticky.vercel.app)

Fast **screenshots** and **screen recordings** that pin as always-on-top sticky tiles — drag into Slack, Mail, Finder, or open **Image Studio** / **Video Studio**.

| Platform | Status |
|----------|--------|
| **macOS 14+ Apple Silicon** | Production — **Developer ID signed + notarized** |
| **Windows x64** | Production installer (Electron companion) |

## Download

### Mac (recommended)

1. [**ScreenshotSticky-macOS-arm64.zip**](https://github.com/johnmatveyev-lab/ScreenshotSticky/releases/latest/download/ScreenshotSticky-macOS-arm64.zip) (notarized)
2. Unzip → drag **ScreenshotSticky.app** into **Applications**
3. Open the app
4. Grant **Screen & System Audio Recording** when asked  
   (System Settings → Privacy & Security → Screen & System Audio Recording)

Gatekeeper should accept the app as **Notarized Developer ID**. If macOS still prompts once, right-click → **Open**.

### Windows

1. Open the latest **[Release](https://github.com/johnmatveyev-lab/ScreenshotSticky/releases/latest)**
2. Download **`ScreenshotSticky-Windows-*-x64.exe`** (NSIS installer)
3. Run the installer and launch **ScreenshotSticky**

## Features

- Full-screen + **region** screenshot / record (`A` drag · `S` drag)
- Clear glass sticky strip with **minimize → floating pill**
- Sticky tiles: preview, dismiss, drag-out, double-click → studios
- **Image Studio:** crop, annotate, adjust, PNG export
- **Video Studio:** trim/split, captions/overlays, export
- **Recording sources:** per-source toggles for Screen, System Audio, Microphone, and connected audio inputs — each saved as its own named audio track (or audio-only `.m4a`)
- Menu bar + Dock, custom folders & shortcuts
- macOS: ScreenCaptureKit · Windows: desktop capture via Electron

## Recording sources (macOS)

Open **Settings → General → Recording Sources** to toggle **Screen**, **System Audio**, the default **Microphone**, and any other connected audio input device independently.

- Defaults to **Screen + System Audio** on first launch.
- Each enabled audio source is written as its own named AAC track (`System Audio`, `Microphone (<device>)`, `Input: <device>`).
- Disable all audio for a video-only `.mp4`, or disable **Screen** for an audio-only `.m4a` (`Recording_audio_*.m4a`).
- Selections persist across launches; unplugged devices stay remembered and resume when reconnected.

## Default shortcuts (macOS)

| Action | Shortcut |
|--------|----------|
| Screenshot | `⌃⌥ Space` |
| Toggle recording | `⌃⌥ ↑` |
| Hold to record | Hold `⌃⌥ ↓` |
| Region screenshot | Press **A**, then drag a box |
| Region record | Press **S**, then drag a box |

Change bindings in **Settings → Shortcuts**.

## Build from source (macOS)

Requires macOS 14+ (Apple Silicon) and Xcode / CLT.

```bash
git clone https://github.com/johnmatveyev-lab/ScreenshotSticky.git
cd ScreenshotSticky
chmod +x scripts/*.sh
./scripts/build-app.sh
open dist/ScreenshotSticky.app
```

### Tests

```bash
./scripts/run-tests.sh          # Core XCTest (needs full Xcode)
cd windows && npm test          # Windows pure core tests
```

### Notarized release (local)

```bash
export SIGN_IDENTITY="Developer ID Application: John Mathews (L85AF3V872)"
export APPLE_ID="you@example.com"
export APPLE_TEAM_ID="L85AF3V872"
export APPLE_APP_SPECIFIC_PASSWORD="xxxx-xxxx-xxxx-xxxx"
INSTALL_TO_APPLICATIONS=0 ./scripts/build-app.sh
./scripts/notarize.sh
# → dist/ScreenshotSticky-macOS-arm64.zip (stapled)
```

### Windows package

```bash
./scripts/package-windows.sh
# or: cd windows && npm install && npm run dist:ci
```

## CI / GitHub secrets (tag `v*`)

| Secret | Purpose |
|--------|---------|
| `APPLE_DEVELOPER_ID_CERT_P12` | Base64 Developer ID Application `.p12` |
| `APPLE_DEVELOPER_ID_CERT_PASSWORD` | Password for that `.p12` |
| `APPLE_TEAM_ID` | Team ID |
| `APPLE_SIGN_IDENTITY` | Optional full identity override |
| `APPLE_ID` + `APPLE_APP_SPECIFIC_PASSWORD` | notarytool auth |
| *or* `APPLE_NOTARY_KEY` + `KEY_ID` + `ISSUER` | App Store Connect API key |

Workflow: [`.github/workflows/release.yml`](.github/workflows/release.yml) — unit tests, macOS zip, Windows installers.

## Permissions (macOS)

| Permission | Required? | Why |
|------------|-----------|-----|
| **Screen & System Audio Recording** | Yes | Capture |
| Accessibility / Input Monitoring | Optional | Extra input hooks |

After rebuilds: toggle Screen Recording **off → on** if TCC glitches.

## Layout

```
ScreenshotSticky/
├── Package.swift
├── Sources/ScreenshotSticky/       # macOS app
├── Sources/ScreenshotStickyCore/   # Shared pure logic (tested)
├── Tests/ScreenshotStickyTests/
├── windows/                        # Windows Electron app
├── website/                        # Marketing lander (Vercel)
├── scripts/build-app.sh
├── scripts/notarize.sh
├── scripts/package-macos.sh
├── scripts/package-windows.sh
└── .github/workflows/release.yml
```

## License

See [LICENSE](LICENSE).
