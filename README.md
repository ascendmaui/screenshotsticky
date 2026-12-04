# ScreenshotSticky

**Website:** [screenshotsticky.vercel.app](https://screenshotsticky.vercel.app) · **Source:** [github.com/ascendmaui/screenshotsticky](https://github.com/ascendmaui/screenshotsticky) · **License:** [MIT](LICENSE)

Fast **screenshots** and **screen recordings** that pin as always-on-top sticky tiles — drag into Slack, Mail, Finder, or open **Image Studio** / **Video Studio**.

| Platform | Status |
|----------|--------|
| **macOS 14+ Apple Silicon** | Production — **Developer ID signed + notarized** (v1.5.0) |
| **Windows x64** | Production installer (Electron companion, v1.5.0) |

## Free and open source: self-host it

License: [MIT](LICENSE)

ScreenshotSticky is MIT-licensed and free to build and run yourself — **no account, no payment, no API key required**.

Requires macOS 14+ (Apple Silicon) and Xcode or Xcode Command Line Tools (Swift 5.9+).

### 1. Clone the repo

```bash
git clone https://github.com/ascendmaui/screenshotsticky && cd screenshotsticky
```

### 2. Build the macOS app

Build a release `.app` bundle with the included build script:

```bash
chmod +x scripts/*.sh
./scripts/build-app.sh
```

`scripts/build-app.sh` runs `swift build -c release`, assembles and ad-hoc signs **`dist/ScreenshotSticky.app`**, and copies it to **`/Applications/ScreenshotSticky.app`** (pass `INSTALL_TO_APPLICATIONS=0 ./scripts/build-app.sh` if you only want `dist/ScreenshotSticky.app`).

For quick development builds without bundling, use SwiftPM directly (`Package.swift`):

```bash
swift build
swift run ScreenshotSticky
```

### 3. Run it and grant permissions

```bash
open dist/ScreenshotSticky.app
# or: open /Applications/ScreenshotSticky.app
```

When prompted (or in **System Settings → Privacy & Security**), grant:

- **Screen & System Audio Recording** — required for screenshots, screen recording, and system audio capture
- **Microphone** — required for microphone capture and Video Studio voiceovers

### 4. Install the `sst` agent CLI (optional)

ScreenshotSticky ships an agent-friendly CLI (`sst`):

```bash
./cli/scripts/install.sh
sst --help
```

See [`cli/AGENTS.md`](cli/AGENTS.md) and [`cli/SKILL.md`](cli/SKILL.md) for command reference and automation patterns — AI agents can load [`cli/SKILL.md`](cli/SKILL.md) directly as a skill.

### 5. Bring your own key? No API key needed

**No API key is required.** All built-in AI helpers — Core Image auto-enhance, Vision OCR label suggestions, on-device Speech caption transcription, and NaturalLanguage voiceover script drafting — run locally on your Mac with zero network calls (see [`Sources/ScreenshotSticky/Editor/AIAssist.swift`](Sources/ScreenshotSticky/Editor/AIAssist.swift)).

`SST_API_KEY` is completely optional and only reports usage to a private broker if you choose to configure one. No account, no payment.

## Don't want to self-host?

If you prefer a pre-built, ready-to-run experience, hosted plans are available at [screenshotsticky.vercel.app/pricing](https://screenshotsticky.vercel.app/pricing):

| Plan | Price | Included |
|------|-------|----------|
| **Free & open source** | **$0** (self-host) | Build from source under the [MIT License](LICENSE) — no account, no payment |
| **Hosted** | **Free 14-day trial, then $5/month** | Signed and notarized app, automatic updates, account, 1,000 screenshots and 100 recordings per month |
| **Premium** | **$10/month** | Everything in Hosted plus unlimited screenshots and recordings and priority support |

Sign up at [screenshotsticky.vercel.app/sign-up](https://screenshotsticky.vercel.app/sign-up) (email, Google, or phone) to start your 14-day free trial. In **Account**, create a Mac app key and paste it in **Settings → Plan** (or connect automatically via the browser). Usage meters live there too.

## Pre-built downloads (v1.5.0)

### Mac (Apple Silicon)

1. Download [**ScreenshotSticky-macOS-arm64.zip**](https://screenshotsticky.vercel.app/downloads/ScreenshotSticky-macOS-arm64.zip) (v1.5.0, notarized) or [**ScreenshotSticky-1.5.0.dmg**](https://screenshotsticky.vercel.app/downloads/ScreenshotSticky-1.5.0.dmg) — or browse all builds on the [Releases page](https://github.com/ascendmaui/screenshotsticky/releases)
   `SHA-256: SHA256_PLACEHOLDER_DMG`
2. Unzip → drag **ScreenshotSticky.app** into **Applications**
3. Open the app
4. Grant **Screen & System Audio Recording** and **Microphone** when asked  
   (System Settings → Privacy & Security)

Gatekeeper should accept the app as **Notarized Developer ID**. If macOS still prompts once, right-click → **Open**.

### Windows

1. Download the [Windows x64 installer](https://screenshotsticky.vercel.app/downloads/ScreenshotSticky-Windows-x64.exe) or open the **[Releases page](https://github.com/ascendmaui/screenshotsticky/releases)** (`ScreenshotSticky-Windows-1.5.0-x64.exe`)
2. Run the installer and launch **ScreenshotSticky**

## Features

- Full-screen + **region** screenshot / record (`A` drag · `S` drag)
- Clear glass sticky strip with **minimize → floating pill**
- Sticky tiles: preview, dismiss, drag-out, double-click → studios
- **Image Studio:** crop, annotate, adjust, on-device OCR & auto-enhance, PNG export
- **Video Studio:** trim/split, on-device captions/overlays, voiceover, export
- **Recording sources:** per-source toggles for Screen, System Audio, Microphone, and connected audio inputs — each saved as its own named audio track (or audio-only `.m4a`)
- Menu bar + Dock, custom folders & shortcuts
- macOS: ScreenCaptureKit · Windows: desktop capture via Electron

## Recording sources (macOS)

Open **Settings → General → Recording Sources** to toggle **Screen**, **System Audio**, the default **Microphone**, and any other connected audio input device independently.

- Defaults to **Screen + System Audio** on first launch.
- Each enabled audio source is written as its own named AAC track (`System Audio`, `Microphone (<device>)`, `Input: <device>`).
- Disable all audio for a video-only `.mp4`, or disable **Screen** for an audio-only `.m4a` (`Recording_audio_*.m4a`).
- Selections persist across launches; unplugged devices stay remembered and resume when reconnected.

## Agents / CLI (`sst`)

ScreenshotSticky includes `sst`, a native macOS 14+ CLI built for AI coding agents (Claude Code, ChatGPT, Google Antigravity, Grok Bot, etc.) and automation scripts — supporting region/window screenshots, multi-track screen & audio recording (`--no-screen`, `--system-audio`, `--mic`, repeatable `--input`), on-device TTS narration, and scripted tutorial videos with `.srt` captions.

**No API key is required.** `SST_API_KEY` and `SST_BROKER_URL` are optional and only for reporting usage to a private `agent-broker`.

```bash
git clone https://github.com/ascendmaui/screenshotsticky && cd screenshotsticky && ./cli/scripts/install.sh
sst doctor --request
sst list sources --json
```

- Agent reference & JSON schemas: [`cli/AGENTS.md`](cli/AGENTS.md)
- Agent skill (`name: screenshotsticky-sst`): [`cli/SKILL.md`](cli/SKILL.md)
- CLI overview: [`cli/README.md`](cli/README.md)

## Default shortcuts (macOS)

| Action | Shortcut |
|--------|----------|
| Screenshot | `⌃⌥ Space` |
| Toggle recording | `⌃⌥ ↑` |
| Hold to record | Hold `⌃⌥ ↓` |
| Region screenshot | Press **A**, then drag a box |
| Region record | Press **S**, then drag a box |

Change bindings in **Settings → Shortcuts**.

## Development & packaging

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
| **Screen & System Audio Recording** | Yes | Capture screen and system audio |
| **Microphone** | For voice/mic | Capture microphone and Video Studio voiceovers |
| Accessibility / Input Monitoring | Optional | Extra input hooks |

After rebuilds: toggle Screen Recording **off → on** if TCC glitches.

## Layout

```
screenshotsticky/
├── Package.swift
├── Sources/ScreenshotSticky/       # macOS app
├── Sources/ScreenshotStickyCore/   # Shared pure logic (tested)
├── Tests/ScreenshotStickyTests/
├── cli/                            # `sst` agent CLI (SwiftPM package, AGENTS.md, SKILL.md)
├── windows/                        # Windows Electron app
├── website/                        # Marketing lander (Vercel)
├── scripts/build-app.sh
├── scripts/notarize.sh
├── scripts/package-macos.sh
├── scripts/package-windows.sh
└── .github/workflows/release.yml
```

---

If ScreenshotSticky is useful to you, [star us on GitHub](https://github.com/ascendmaui/screenshotsticky).

## License

ScreenshotSticky is open source under the [MIT License](LICENSE).
