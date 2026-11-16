# WS1: `sst`, the ScreenshotSticky CLI for AI agents (design + status)

Status (2026-11-16, ET): v0.1.0 builds and passes tests on JohnsMacBookMax (macOS 26.3, Swift 6.2.4, arm64).
Code: `/workspace/screenshotsticky/cli` (box) and `~/sst-dev/cli` (Max); see "Where the code lives" below.

## Goal
Any coding agent can capture, record, narrate, title, stitch and export a YouTube-ready tutorial **non-interactively**,
with every action attributed to that agent. The moat is that the agent wrote the code, so it writes the script and narration too.

## Shape
- A native Swift Package, single executable `sst`, macOS 14+ (ScreenCaptureKit `SCScreenshotManager` needs 14).
  It has no third-party dependencies and no ffmpeg; everything is Apple frameworks plus `/usr/bin/say` and `/usr/bin/afconvert`.
- It is standalone from the app target on purpose, so it can't break the app build. It mirrors the app's capture approach
  (SCStream to AVAssetWriter, region via `sourceRect`). Later (WS6) it ships inside `ScreenshotSticky.app/Contents/MacOS/sst`.

| Area | API |
|---|---|
| Still capture (display / region / window / app) | ScreenCaptureKit `SCScreenshotManager.captureImage` to PNG |
| Screen recording (+ optional system audio) | `SCStream` to `AVAssetWriter` (H.264 .mov, AAC) |
| Voice / mic | `AVAudioRecorder` (AAC m4a), muxed with the screen at stop |
| Narration (TTS) | macOS `say` to AIFF, then `afconvert` to AAC m4a (free, on-device, 196 voices on the Max) |
| Title / slide cards | CoreGraphics + AppKit text to a still H.264 clip |
| Stitch / mix / export | `AVMutableComposition` + `AVMutableVideoComposition` (letterbox to 1920x1080), then `AVAssetExportSession` MP4 (H.264/AAC, faststart) |
| Captions | `.srt` generated from the agent's own narration text and segment timings |

## Commands (all non-interactive; one JSON object on stdout; `--json` = single line)
```
doctor [--request]            permissions, host app, displays, mics, voices (--request triggers macOS prompts)
list displays|windows|mics|voices
capture [--display N|--window ID|--app BUNDLE] [--region x,y,w,h] [--no-cursor] -o shot.png
record [--duration S] [--mic] [--system-audio] [--fps 30] [target] -o rec.mp4    foreground; SIGINT/SIGTERM stops
record start [...] [--session ID] -o rec.mp4 / record stop [--session ID] / record status
voice [--duration S] -o v.m4a
say "text" [--voice V] [--rate WPM] -o n.m4a
title --text T [--subtitle S] [--duration 3] [--size 1920x1080] [--image png] -o t.mp4
stitch a.mp4 b.mov ... [--audio n.m4a] [--size 1920x1080] -o out.mp4
export in.mov [--size 1920x1080] -o out.mp4
probe file
tutorial script.json [-o out.mp4] [--plan] [--fallback-slides]
usage [--agent A] [--since ISO] [--tail N]
serve | daemon start|stop|status
```
Region coordinates are display points with a top-left origin, which is what agents see in screenshots ÷ backing scale.
Exit codes are stable: 0 ok, 1 failure, 2 usage, 3 permission (TCC), 4 no device, 6 auth, 7 timeout.
Errors are `{"ok":false,"error":{"kind","message","hint","exit_code"}}`.

## Tutorial pipeline (`sst tutorial`)
The JSON script has segments `title | slide | image | screen | clip`. Each one can carry `narration`, which gets synthesized first,
and the segment lasts max(narration + pad, min_duration, actions). `screen` segments start a recording, run the agent's
`actions` (`run` shell command with timeout, `open` URL/app, `wait` seconds), hold until the narration ends, then stop.
Then: stitch, letterbox to 1080p, export MP4, write `.srt` captions and a `.manifest.json` (per-segment timings and build ms;
this feeds WS2/WS3). `--plan` dry-runs. `--fallback-slides` turns screen segments into captioned slides when Screen Recording
isn't granted, so the pipeline still finishes headless. Example: `cli/examples/demo-tutorial.json`.
(YAML scripts: later; JSON only today.)

## Concurrency: the capture broker (`sst serve`)
Field finding on macOS 26.3: several short-lived `sst` processes hitting ScreenCaptureKit at once under the same host app
cause stalls and spurious "user declined TCCs" errors. Measured runs:
- Naive: 0 of 5 concurrent stills finished (they hung).
- With cross-process flock + timeouts: stills went to 10/10, but mixed recordings still failed 3 of 7.

**Fix:** one broker process per Mac owns every SCK session. `capture/record/list/doctor/tutorial` auto-route to it over
a 0600 Unix socket (`~/Library/Application Support/ScreenshotSticky/cli/sstd.sock`), and the other commands run locally.
With the broker:
- 5 agents × (record + capture) all succeeded (10/10, 9 s wall), twice.
- 5 agents × 5 recordings + 5 stills at once also succeeded.
- Detached `record start`/`stop` sessions from two agents ran in parallel, one of them with mic.

Without the broker, the flock + timeout + retry path still works for one-at-a-time use. `SST_NO_DAEMON=1` forces direct mode.

## Auth hook (WS2 slots in here)
- Identity: `--agent` or `SST_AGENT` ∈ {claude-code, chatgpt, antigravity, grok-bot, supergrok, human}. `SST_API_KEY` is read
  from the env only; **only a sha256 prefix fingerprint is stored** (verified: 0 key strings in the ledger). `SST_REQUIRE_AUTH=1`
  refuses keyless calls (exit 6).
- `AuthProvider` protocol, with `LocalStubAuth` today (`auth_mode:"unverified"`). WS2 replaces it with a verifying provider.
- Ledger: `~/Library/Application Support/ScreenshotSticky/cli/usage.jsonl` gets one line per invocation (O_APPEND + flock, safe
  under concurrency). Fields: ts, v, agent, key_fp, auth_mode, run_id, command, redacted args, exit_code, error_kind, error,
  duration_ms, media_seconds, output, host, pid. `sst usage` summarizes per agent: commands, failures, media seconds, by command.

## TCC permissions: a human step, once per Mac per host app
macOS attributes capture to the **responsible app** that launched `sst` (Terminal, iTerm, Cursor, Claude desktop, the
"Grok Bot Helper" runner, or launchd for the broker), not to `sst` itself. Each one needs these toggled on in System Settings > Privacy & Security:
- **Screen & System Audio Recording** (capture/record)
- **Microphone** (voice / `--mic`)

`sst doctor --json` reports the host app and status. `sst doctor --request` raises the prompts. On the MacBook Max both are
**already granted** to "Grok Bot Helper", which is why the real tests ran. Other Macs and other agent hosts still need John.
We never try to bypass TCC.
Long-term fix (WS5/WS6): run the broker inside the signed ScreenshotSticky.app (Developer ID L85AF3V872), so the one grant
John already gives the app covers every agent.

## Known limits / next
- Unsigned dev binary: TCC grants for a launchd-run broker are keyed to the binary, and a rebuild may re-prompt. Signing fixes that (WS6).
- `--mic-device` is accepted but the system default mic is used. Mic + system audio are mixed at export (no ducking yet).
- No keystroke/click automation in `actions` (that would need Accessibility permission); agents drive via shell/`open`.
- macOS 13 iMac can't run it (SCScreenshotManager needs 14+). The Intel MacBook (macOS 15.7) should build x86_64 but is untested.

## Where the code lives
- Box: `/workspace/screenshotsticky/cli` (Swift package), `cli/examples/demo-tutorial.json`, `cli/scripts/smoke.sh`.
- Max: `~/sst-dev/cli` (build + test outputs in `~/sst-dev/out*`, isolated ledgers in `~/sst-dev/home*`).
- Pro (canonical app repo `~/ScreenshotSticky`): local branch `feat/sst-cli` in a separate worktree `~/ScreenshotSticky-sst`,
  committed under `cli/`. It can't be pushed: `origin` (johnmatveyev-lab/ScreenshotSticky) returns "Repository not found".
