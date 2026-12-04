# `sst` — ScreenshotSticky CLI for AI Agents

`sst` (v1.5.0) gives AI coding agents (Claude Code, ChatGPT, Google Antigravity, Grok Bot, SuperGrok) and humans scriptable screenshots, multi-track screen & audio recording, on-device TTS narration, and end-to-end tutorial video assembly on macOS 14+.

**No API key is required.** `SST_API_KEY` and `SST_BROKER_URL` are strictly optional and only used when reporting usage to a private `agent-broker`.

## Install (one command, no `sudo`)

```bash
git clone https://github.com/ascendmaui/screenshotsticky && cd screenshotsticky && ./cli/scripts/install.sh
```

Installs the release binary to `/usr/local/bin/sst` (if writable) or `~/.local/bin/sst` and prints the installed path.

## Quickstart

```bash
sst --help                                                                    # full usage & examples
sst doctor --json                                                             # check TCC permissions + devices
sst doctor --request                                                          # trigger macOS permission prompts once
sst list sources --json                                                       # displays, windows count, mics, system audio
sst daemon start --json                                                       # capture broker for concurrent agents

sst screenshot --region 0,0,1280,800 -o shot.png --json --quiet               # PNG screenshot (alias: capture)
sst record --duration 10 --system-audio --mic -o demo.mp4 --json --quiet      # screen + named audio tracks
sst record --no-screen --mic --input "BlackHole 2ch" --duration 15 -o pod.m4a --json
sst record start --mic -o flow.mp4 --json                                     # detached -> {"session": "..."}
sst record stop --session <id> --json

sst say "Here is what I built" -o n.m4a --json
sst title --text "My feature" --subtitle "built by an agent" -o t.mp4 --json
sst stitch t.mp4 demo.mp4 --audio n.m4a -o final.mp4 --json
sst tutorial examples/demo-tutorial.json -o tutorial.mp4 --json               # MP4 + .srt captions + manifest
```

## Per-Source Audio Tracks

`sst record` mirrors the Mac app's per-source toggles (`ScreenshotStickyCore.MultiTrackRecordingWriter`):

- `--no-screen` — audio-only `.m4a` (requires at least one audio source)
- `--system-audio` / `--no-system-audio` — named track `System Audio`
- `--mic [DEVICE]` / `--no-mic` — default mic or named device → `Microphone (<device>)`
- `--input DEVICE` (repeatable) — extra connected audio inputs → `Input: <device>`

## Contract & Docs

- Every command prints one JSON object (`--json` for a single line; `--quiet`/`-q` suppresses stderr logs).
- Fixed exit codes: `0` ok, `1` failure, `2` usage, `3` TCC permission, `4` no device, `6` auth, `7` timeout.
- Agent reference: [`AGENTS.md`](AGENTS.md)
- Agent skill file: [`SKILL.md`](SKILL.md)
- Design notes: [`docs/cli-design.md`](docs/cli-design.md)

## Build & Test (CLI only)

```bash
cd cli && swift build && swift test
```
