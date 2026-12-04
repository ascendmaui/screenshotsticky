# `sst` — Agent Guide (ScreenshotSticky CLI)

`sst` is a native macOS 14+ CLI for AI coding agents to take screenshots, record screen + multi-track audio, record audio-only `.m4a`, synthesize on-device TTS narration, stitch clips, and build complete tutorial videos with `.srt` captions — all non-interactively with machine-readable JSON output and stable exit codes.

**No API key is required.** `sst` works completely locally and offline out of the box. `SST_API_KEY` and `SST_BROKER_URL` are optional and only used if you want to report usage to a private `agent-broker`.

## Install (one command, no `sudo`)

```bash
git clone https://github.com/ascendmaui/screenshotsticky && cd screenshotsticky && ./cli/scripts/install.sh
```

`install.sh` builds a release binary and installs `sst` to `/usr/local/bin/sst` (if writable) or `~/.local/bin/sst`, then prints the installed path. Ensure `~/.local/bin` is on your `PATH`.

## Permissions (macOS TCC — once per Mac per host app)

macOS grants privacy permissions to the **responsible host app** that launches `sst` (Terminal, iTerm2, Cursor, VS Code, agent runner, etc.):

- **Screen & System Audio Recording** — required for `screenshot`/`capture`, screen `record`, `--system-audio`, `list displays`, `list windows`, and `screen` segments in `tutorial`.
- **Microphone** — required for `--mic`, `--input`, and `voice`.

Run once interactively to check status and trigger macOS prompts:

```bash
sst doctor --json
sst doctor --request
```

If macOS toggles a permission on for your host app, quit and relaunch that host app once.

## Global Flags & Environment Variables

| Flag / Env | Meaning |
|---|---|
| `--json` | Emit compact single-line JSON on stdout (always use in scripts/agents; suppresses interactive prompts) |
| `-q`, `--quiet` | Suppress non-JSON stderr chatter and interactive prompts |
| `--agent NAME` / `SST_AGENT` | Tag runs in the local ledger (e.g. `claude-code`, `chatgpt`, `antigravity`) |
| `-o`, `--output PATH` | Output file path. Defaults to `~/Pictures/ScreenshotSticky/` (screenshots) or `~/Movies/ScreenshotSticky/` (recordings/audio/video). Always returned in `"output"`. |
| `SST_HOME` | Override state/config directory (ledger, sessions, daemon socket, star flag) |
| `SST_NO_DAEMON=1` | Bypass the background `sstd` capture broker for one invocation |
| `SST_NO_STAR=1` | Disable the one-time interactive star prompt (automatically off with `--json`, `--quiet`, non-TTY, or `CI`) |
| `SST_API_KEY` | Optional; only for syncing usage to a private `agent-broker` (not required) |
| `SST_BROKER_URL` | Optional; custom private `agent-broker` URL |
| `SST_REQUIRE_AUTH=1` / `SST_OFFLINE=1` | Optional broker auth controls |

## Exit Codes & Error Shape

| Code | Meaning |
|---|---|
| `0` | Success (`"ok": true`) |
| `1` | Runtime failure (IO, encoder, unexpected error) |
| `2` | Usage error (bad flags/arguments) |
| `3` | TCC permission missing (Screen & System Audio Recording or Microphone) |
| `4` | No matching display, window, app, or audio input device |
| `6` | Auth failed (only if `SST_REQUIRE_AUTH=1` or invalid `SST_API_KEY`) |
| `7` | Timeout (ScreenCaptureKit or action timed out) |

All errors emit one JSON object on stdout:

```json
{"ok":false,"command":"screenshot","error":{"kind":"permission_denied","message":"...","hint":"...","exit_code":3}}
```

## Concurrency (`sst daemon start`)

When multiple agents capture or record concurrently on the same Mac, start the per-Mac capture broker once:

```bash
sst daemon start --json
sst daemon status --json
sst daemon stop --json
```

When running, `screenshot`/`capture`, `record`, `list`, `doctor`, and `tutorial` automatically route through `sstd` over a `0600` Unix socket so concurrent ScreenCaptureKit sessions never stall each other. Use `SST_NO_DAEMON=1` to bypass it.

## Commands & JSON Shapes

### `sst doctor [--request] --json`
Check permissions, host app, displays, microphones, and directories.
```json
{"ok":true,"version":"1.5.0","macos":"15.4.0","host_app":"iTerm.app","permissions":{"screen_recording":"granted","microphone":"granted"},"system_audio_available":true,"displays":[{"index":1,"id":1,"width":1728,"height":1117,"main":true}],"microphones":[{"id":"BuiltInMicrophoneDevice","name":"MacBook Pro Microphone","is_default":true}],"tts_voices":196,"ledger":"...","media_dir":"...","pictures_dir":"...","movies_dir":"..."}
```

### `sst list sources|displays|windows|mics|voices --json`
- `sst list sources --json` — one-shot snapshot of displays, `windows_count`, microphones, per-source `audio_sources` catalog (`audio.system`, `audio.mic`, `audio.device:<uid>`), `system_audio_available`, and `permissions`, matching the Mac app's per-source model:
```json
{"ok":true,"screen":{"id":"screen","available":true,"displays_count":1},"displays":[{"index":1,"id":1,"width":1728,"height":1117,"main":true}],"windows_count":12,"microphones":[{"id":"BuiltInMicrophoneDevice","source_id":"audio.mic","name":"MacBook Pro Microphone","is_default":true,"track_title":"Microphone (MacBook Pro Microphone)"}],"audio_sources":[{"id":"audio.system","kind":"systemAudio","name":"System Audio","track_title":"System Audio","is_default":false,"available":true},{"id":"audio.mic","kind":"microphone","name":"MacBook Pro Microphone","track_title":"Microphone (MacBook Pro Microphone)","is_default":true,"device_uid":"BuiltInMicrophoneDevice","available":true}],"system_audio_available":true,"system_audio":{"id":"audio.system","supported":true,"available":true,"track_title":"System Audio","requires_permission":"Screen & System Audio Recording"},"permissions":{"screen_recording":"granted","microphone":"granted"}}
```
- `sst list displays --json` -> `{"ok":true,"displays":[...]}`
- `sst list windows --json` -> `{"ok":true,"windows":[{"id":412,"app":"Safari","bundle_id":"com.apple.Safari","title":"...","frame":[x,y,w,h]}]}`
- `sst list mics --json` -> `{"ok":true,"microphones":[{"id":"...","source_id":"audio.mic","name":"...","is_default":true,"track_title":"..."}]}`
- `sst list voices --json` -> `{"ok":true,"voices":[{"name":"Samantha","locale":"en_US"}]}`

### `sst screenshot` (alias: `sst capture`)
Flags: `--display N | --window ID | --app BUNDLE`, `--region x,y,w,h` (display points, top-left origin), `--no-cursor`, `-o PATH`.
```json
{"ok":true,"command":"screenshot","output":"/Users/.../shot.png","width":2560,"height":1600,"target":"region 0,0,1280,800 on display 1","attempts":1,"elapsed_ms":145}
```

### `sst record` (foreground and `start|stop|status`)
Per-source toggles (each enabled audio source writes its own named AAC track):
- `--no-screen` — audio-only `.m4a` (requires at least one audio source; does not need Screen Recording if `--system-audio` is off)
- `--system-audio` / `--no-system-audio` — track `"System Audio"`
- `--mic [DEVICE]` / `--no-mic` — default mic or match `DEVICE` by name/UID -> track `"Microphone (<device>)"`
- `--input DEVICE` (repeatable) — extra audio input(s) -> track `"Input: <device>"`
- Target & timing: `--display N`, `--window ID`, `--app BUNDLE`, `--region x,y,w,h`, `--fps 30`, `--no-cursor`, `--duration S`, `--max-duration S`, `-o PATH`.

Foreground result:
```json
{"ok":true,"command":"record","output":"/Users/.../demo.mp4","seconds":10.04,"media_seconds":10.04,"screen":true,"frames":301,"mic":true,"system_audio":true,"tracks":[{"id":"audio.system","title":"System Audio","samples":470},{"id":"audio.mic","title":"Microphone (MacBook Pro Microphone)","samples":470}]}
```
Detached workflow:
- `sst record start [opts] [--session ID] -o demo.mp4 --json` -> `{"ok":true,"session":"rec-a1b2c3d4","pid":12345,"state":"recording","output":"/path/demo.mp4","screen":true,"tracks":[...]}`
- `sst record status [--session ID] --json` -> `{"ok":true,"sessions":[...]}`
- `sst record stop [--session ID] --json` -> same final payload as foreground `record` plus `"session"` and `"state":"finished"`.

### Media, TTS, Tutorial, Utility Commands
- `sst voice [--duration S] -o voice.m4a --json` -> `{"ok":true,"output":"...","seconds":5.2,"media_seconds":5.2}`
- `sst say "Hello" [--voice Samantha] [--rate 185] -o n.m4a --json` -> `{"ok":true,"output":"...","seconds":1.4,"media_seconds":1.4,"chars":5}`
- `sst title --text "Intro" [--subtitle "..."] [--duration 3] [--size 1920x1080] [--image img.png] -o t.mp4 --json` -> `{"ok":true,"output":"...","seconds":3,"size":"1920x1080"}`
- `sst stitch a.mp4 b.mp4 [--audio n.m4a] [--size 1920x1080] -o out.mp4 --json` -> `{"ok":true,"output":"...","seconds":12.4,"inputs":2,"media_seconds":12.4}`
- `sst export in.mov [--size 1920x1080] -o out.mp4 --json` -> `{"ok":true,"output":"...","seconds":12.4,"bytes":4120000,"tracks":[...],"media_seconds":12.4}`
- `sst probe file.mp4 --json` -> `{"ok":true,"output":"...","seconds":10.0,"bytes":2048000,"tracks":[{"type":"vide","codec":"avc1","width":1920,"height":1080,"fps":30},{"type":"soun","codec":"aac","title":"System Audio"}]}`
- `sst tutorial script.json [-o out.mp4] [--plan] [--fallback-slides] --json` -> `{"ok":true,"output":"...","captions":".../out.srt","seconds":24.0,"tracks":[...],"segments":[...],"parts_dir":"..."}` (also writes `<out>.manifest.json`).
- `sst usage [--agent NAME] [--since ISO] [--tail N] --json` -> `{"ok":true,"ledger":"...","records":42,"agents":{...},"tail":[]}`
- `sst sync [--dry-run] [--batch 500] --json` -> uploads ledger lines to an optional private broker (requires `SST_API_KEY`).
- `sst version --json` -> `{"ok":true,"command":"version","version":"1.5.0"}`

## Recipes

### 1. List available sources before recording
```bash
sst list sources --json --quiet
```

### 2. Screenshot a region
```bash
sst screenshot --region 0,0,1280,800 --no-cursor -o ./shot.png --json --quiet
```

### 3. Record 10 seconds with microphone (and optional system audio + extra input)
```bash
# Screen + default mic (10s)
sst record --duration 10 --mic -o ./demo.mp4 --json --quiet

# Screen + system audio + named mic + extra audio device (3 separate named AAC tracks)
sst record --duration 10 --system-audio --mic "MacBook Pro Microphone" --input "BlackHole 2ch" -o ./multi.mp4 --json --quiet

# Audio-only .m4a (no screen)
sst record --no-screen --mic --duration 10 -o ./notes.m4a --json --quiet
```

### 4. Make a narrated tutorial video
```bash
# Validate and preview the plan without capturing
sst tutorial cli/examples/demo-tutorial.json --plan --json

# Render full MP4 + .srt captions + .manifest.json
sst tutorial cli/examples/demo-tutorial.json -o ./tutorial.mp4 --json --quiet
```
