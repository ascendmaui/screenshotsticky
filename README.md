# ScreenshotSticky

**Website:** [screenshotsticky.vercel.app](https://screenshotsticky.vercel.app)

Fast **screenshots** and **screen recordings** that pin as always-on-top sticky tiles — drag into Slack, Mail, Finder, or open **Image Studio** / **Video Studio**.

| Platform | Status |
|----------|--------|
| **macOS 14+ Apple Silicon** | Production — **Developer ID signed + notarized** |
| **Windows x64** | Production installer (Electron companion) |

## Download

Get the app from **[screenshotsticky.vercel.app](https://screenshotsticky.vercel.app)** — the source repo is private.

### Mac (recommended)

1. [**ScreenshotSticky-macOS-arm64.zip**](https://screenshotsticky.vercel.app/downloads/ScreenshotSticky-macOS-arm64.zip) (notarized)
2. Unzip → drag **ScreenshotSticky.app** into **Applications**
3. Open the app
4. Grant **Screen & System Audio Recording** when asked  
   (System Settings → Privacy & Security → Screen & System Audio Recording)

Gatekeeper should accept the app as **Notarized Developer ID**. If macOS still prompts once, right-click → **Open**.

### Windows

1. Download the [Windows x64 installer](https://screenshotsticky.vercel.app/downloads/ScreenshotSticky-Windows-x64.exe)
2. Run the installer and launch **ScreenshotSticky**

## Pricing

Create a free account, then subscribe to capture. Screenshots and video recordings are metered separately.

| Plan | Price | Screenshots | Video recordings |
|------|-------|-------------|------------------|
| Starter | $1 / mo | 200 | 50 |
| Plus | $9 / mo | 1,000 | 500 |
| Unlimited | $20 / mo | Unlimited | Unlimited |

Sign up at [screenshotsticky.vercel.app/sign-up](https://screenshotsticky.vercel.app/sign-up) (email, Google, or phone). In **Account**, create a Mac app key and paste it in **Settings → Plan**. Usage meters live there too.

## Features

- Full-screen + **region** screenshot / record (`A` drag · `S` drag)
- Clear glass sticky strip with **minimize → floating pill**
- Sticky tiles: preview, dismiss, drag-out, double-click → studios
- **Image Studio:** crop, annotate, adjust, PNG export
- **Video Studio:** trim/split, captions/overlays, export
- Menu bar + Dock, custom folders & shortcuts
- macOS: ScreenCaptureKit · Windows: desktop capture via Electron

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
