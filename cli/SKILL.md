---
name: screenshotsticky-sst
description: Capture macOS screenshots, multi-track screen/audio recordings, on-device TTS narration, and scripted tutorial videos with the `sst` CLI (JSON output, stable exit codes, no API key required).
---

# ScreenshotSticky `sst` CLI Skill

Use `sst` on macOS 14+ whenever you need scriptable screenshots, screen recordings with independent named audio tracks, audio-only `.m4a` recordings, on-device narration (`say`), or end-to-end narrated tutorial videos with `.srt` captions.

**No API key is required.** `SST_API_KEY` and `SST_BROKER_URL` are strictly optional and only used when reporting usage to a private `agent-broker`.

## 1. Install & Preflight

One-command install (builds release binary, installs to `/usr/local/bin` if writable or `~/.local/bin` without `sudo`):

```bash
git clone https://github.com/ascendmaui/screenshotsticky && cd screenshotsticky && ./cli/scripts/install.sh
```

Always check readiness before capturing:

```bash
sst doctor --json --quiet
sst list sources --json --quiet
```

If TCC permissions (**Screen & System Audio Recording** or **Microphone**) are missing (exit code `3`), ask the human to run once from the host app:

```bash
sst doctor --request
```

Then enable the host app in **System Settings → Privacy & Security → Screen & System Audio Recording** and **Microphone**, and restart the host app if needed.

## 2. Always Use Agent-Safe Flags

- Pass `--json --quiet` on every command: single-line JSON on stdout, zero stderr chatter, and interactive prompts disabled.
- Pass `--agent <your-name>` (or set `SST_AGENT`) to tag runs in the local usage ledger.
- Pass `-o /path/to/file` (or omit to use defaults in `~/Pictures/ScreenshotSticky` / `~/Movies/ScreenshotSticky`); always read the resolved path from `"output"` in the JSON response.
- If multiple agents capture concurrently on one Mac, start the broker once:

```bash
sst daemon start --json --quiet
```

## 3. Core Commands & JSON Shapes

| Command | Purpose | Key JSON fields |
|---|---|---|
| `sst list sources --json` | Displays, window count, mics/inputs, system audio availability | `displays`, `windows_count`, `microphones`, `audio_sources`, `system_audio_available`, `permissions` |
| `sst list displays\|windows\|mics\|voices --json` | Detailed per-category listing | `displays` / `windows` / `microphones` / `voices` |
| `sst screenshot [--display N\|--window ID\|--app BUNDLE] [--region x,y,w,h] [--no-cursor] -o out.png --json` | PNG screenshot (alias: `capture`) | `output`, `width`, `height`, `target`, `elapsed_ms` |
| `sst record [--no-screen] [--system-audio\|--no-system-audio] [--mic [DEVICE]\|--no-mic] [--input DEVICE]... [--duration S] [-o out.mp4\|.m4a] --json` | Foreground screen/audio recording with named AAC tracks | `output`, `seconds`, `screen`, `frames`, `mic`, `system_audio`, `tracks` |
| `sst record start\|stop\|status ... --json` | Detached background recording session | `session`, `pid`, `state`, `output`, `seconds`, `tracks` |
| `sst voice [--duration S] -o voice.m4a --json` | Simple microphone-only `.m4a` | `output`, `seconds` |
| `sst say "text" [--voice V] [--rate WPM] -o n.m4a --json` | On-device macOS TTS narration | `output`, `seconds`, `chars` |
| `sst title --text "..." [--subtitle "..."] [--duration 3] -o t.mp4 --json` | Render title/slide video clip | `output`, `seconds`, `size` |
| `sst stitch a.mp4 b.mp4 [--audio n.m4a] -o out.mp4 --json` | Concatenate clips + optional audio overlay | `output`, `seconds`, `inputs` |
| `sst export in.mov [--size 1920x1080] -o out.mp4 --json` | YouTube-ready 1080p H.264/AAC MP4 | `output`, `seconds`, `bytes`, `tracks` |
| `sst probe file.mp4 --json` | Inspect duration, bytes, codecs, and track titles | `output`, `seconds`, `bytes`, `tracks` |
| `sst tutorial script.json [-o out.mp4] [--plan] [--fallback-slides] --json` | Full narrated tutorial MP4 + `.srt` + `.manifest.json` | `output`, `captions`, `seconds`, `segments` |
| `sst daemon start\|stop\|status --json` | Manage background `sstd` capture broker | `state`, `pid`, `socket` |
| `sst usage [--agent A] [--tail N] --json` | Local per-agent invocation ledger | `ledger`, `records`, `agents` |
| `sst version --json` | CLI version (`1.5.0`) | `version` |

### Per-Source Named Audio Tracks on `sst record`

Each enabled audio source writes its own named AAC track (matching the ScreenshotSticky Mac app):
- `--system-audio` → `"System Audio"`
- `--mic` or `--mic "Device Name"` → `"Microphone (<device>)"`
- `--input "Device Name"` (repeatable) → `"Input: <device>"`
- `--no-screen` → audio-only `.m4a` (requires at least one audio source)

## 4. Exit Codes

- `0` — OK
- `1` — Runtime failure
- `2` — Bad arguments / usage error
- `3` — Missing macOS TCC permission (Screen & System Audio Recording or Microphone)
- `4` — Requested display, window, app, or audio input not found
- `6` — Auth failure (only if `SST_REQUIRE_AUTH=1` or invalid `SST_API_KEY`)
- `7` — Timeout (retry once, or run `sst daemon start`)

## 5. Recipes

### List sources
```bash
sst list sources --json --quiet
```

### Screenshot a region
```bash
sst screenshot --region 0,0,1280,800 -o shot.png --json --quiet
```

### Record 10 seconds with mic (and detached start/stop)
```bash
sst record --duration 10 --mic -o demo.mp4 --json --quiet

# Or detached while driving an app:
SESSION=$(sst record start --region 0,0,1280,800 --system-audio --mic -o flow.mp4 --json --quiet | jq -r .session)
# ... perform steps ...
sst record stop --session "$SESSION" --json --quiet
```

### Make a tutorial
```bash
sst tutorial cli/examples/demo-tutorial.json --plan --json --quiet
sst tutorial cli/examples/demo-tutorial.json -o tutorial.mp4 --json --quiet
```

See [cli/AGENTS.md](AGENTS.md) for full JSON payload examples and environment variable reference.
