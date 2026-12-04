import Foundation

/// Central help text for top-level `sst --help` / `sst help` and per-command `sst <cmd> --help`.
public enum HelpText {
    public static var main: String {
        """
        sst \(sstVersion) — ScreenshotSticky CLI for AI agents (screenshots, multi-track recordings, TTS, tutorials)

        USAGE:
          sst <command> [options] [global flags]
          sst help [command]
          sst <command> --help

        COMMANDS:
          screenshot / capture   Take a PNG screenshot of a display, region, window, or app
          record                 Record screen and/or multi-track audio (foreground or start|stop|status)
          list                   Inspect sources, displays, windows, mics, or TTS voices
          doctor                 Check macOS permissions, host app, displays, and audio devices
          voice                  Record microphone-only audio (.m4a)
          say / tts              Synthesize on-device speech narration (.m4a via macOS say)
          title                  Render a title/slide video clip (.mp4)
          stitch                 Concatenate video clips with optional narration audio
          export                 Export YouTube-ready 1080p H.264/AAC MP4
          probe                  Inspect duration, size, and tracks of a media file
          tutorial               Build a full narrated tutorial video + .srt captions from JSON
          daemon                 Manage the background capture broker (start|stop|status)
          serve                  Run the per-Mac capture broker in the foreground
          usage                  Show per-agent local usage ledger summary
          sync                   Upload ledger lines to an optional private agent-broker
          version                Print sst version
          help                   Show this help or help for a specific subcommand

        GLOBAL FLAGS:
          --json                 Emit compact single-line JSON on stdout (disables interactive prompts)
          -q, --quiet            Suppress non-JSON stderr logs and interactive prompts
          --agent NAME           Tag invocation in local ledger (e.g. claude-code, chatgpt, antigravity)
          -o, --output PATH      Output file path (sensible defaults in ~/Pictures or ~/Movies/ScreenshotSticky)
          -h, --help             Show top-level or subcommand help

        EXIT CODES:
          0  ok
          1  runtime failure (IO, encoder, unexpected error)
          2  usage error (invalid flags or arguments)
          3  TCC permission missing (Screen & System Audio Recording or Microphone)
          4  no matching device, display, window, or audio input found
          6  authentication failed (only when SST_REQUIRE_AUTH=1 or invalid SST_API_KEY)
          7  timeout (ScreenCaptureKit or action timed out)

        ENVIRONMENT VARIABLES:
          SST_AGENT              Default --agent name for the local usage ledger
          SST_HOME               Override state/config directory (ledger, sessions, socket, star flag)
          SST_NO_DAEMON=1        Bypass the background sstd capture broker
          SST_NO_STAR=1          Disable the one-time honor-system star prompt (also off in CI)
          SST_API_KEY            Optional; only for reporting usage to a private agent-broker (no key required)
          SST_BROKER_URL         Optional; override private agent-broker URL
          SST_REQUIRE_AUTH=1     Optional; require SST_API_KEY verification
          SST_OFFLINE=1          Skip broker verification when SST_API_KEY is set

        EXAMPLES:
          # List all displays, window count, microphones, and system audio availability
          sst list sources --json

          # Capture a region of the main display to a PNG
          sst screenshot --region 0,0,1280,800 -o shot.png --json

          # Record 10s of screen + system audio + default mic as separate named tracks
          sst record --duration 10 --system-audio --mic -o demo.mp4 --json

          # Audio-only recording (.m4a) with mic + an extra audio input device
          sst record --no-screen --mic --input "BlackHole 2ch" --duration 15 -o audio.m4a --json
        """
    }

    public static func forCommand(_ command: String) -> String? {
        switch command {
        case "screenshot", "capture":
            return """
            sst \(command) — Capture a PNG screenshot via ScreenCaptureKit

            USAGE:
              sst screenshot [target options] [options] [-o PATH] [--json] [--quiet]
              sst capture    [target options] [options] [-o PATH] [--json] [--quiet]

            TARGET OPTIONS:
              --display N            1-based display index (default: main display; see `sst list displays`)
              --window ID            Capture a single window by ID (see `sst list windows`)
              --app BUNDLE_ID        Capture only windows belonging to a bundle ID (e.g. com.apple.Safari)
              --region x,y,w,h       Crop rect in display points (top-left origin)

            OPTIONS:
              --no-cursor            Hide the mouse cursor
              -o, --output PATH      Output PNG path (default: ~/Pictures/ScreenshotSticky/screenshot-<ts>.png)
              --json                 Compact single-line JSON output
              -q, --quiet            Suppress stderr logs

            OUTPUT JSON:
              {"ok":true,"output":"/path/shot.png","width":2560,"height":1600,"target":"...","attempts":1,"elapsed_ms":120}

            EXAMPLES:
              sst screenshot -o full.png --json
              sst screenshot --region 0,0,1280,800 --no-cursor -o region.png --json
              sst capture --window 412 -o window.png --json
            """

        case "record":
            return """
            sst record — Record screen and/or multi-track audio (foreground or detached start/stop/status)

            USAGE:
              sst record [sources] [target] [--duration S] [--fps 30] [-o PATH] [--json] [--quiet]
              sst record start [same opts] [--session ID] [-o PATH] [--json]
              sst record stop [--session ID] [--timeout S] [--json]
              sst record status [--session ID] [--json]

            SOURCE TOGGLES (each enabled audio source writes its own named AAC track):
              --no-screen            Disable screen capture (audio-only .m4a; requires >= 1 audio source)
              --system-audio         Capture system audio -> track "System Audio"
              --no-system-audio      Explicitly disable system audio (default: off unless --system-audio)
              --mic [DEVICE]         Capture microphone (default input, or match DEVICE by name/UID)
                                     -> track "Microphone (<device>)"
              --no-mic               Explicitly disable microphone
              --input DEVICE         Add extra audio input by name/UID (repeatable)
                                     -> track "Input: <device>"

            TARGET & ENCODING OPTIONS:
              --display N            1-based display index (default: main display)
              --window ID            Record a single window by ID
              --app BUNDLE_ID        Record only windows of a bundle ID
              --region x,y,w,h       Crop rect in display points (top-left origin)
              --fps N                Frame rate (default: 30)
              --no-cursor            Hide the mouse cursor
              --duration S           Stop automatically after S seconds (foreground; SIGINT also stops)
              --max-duration S       Safety cap in seconds (default: 3600)
              -o, --output PATH      Output file (default: ~/Movies/ScreenshotSticky/recording-<ts>.mp4,
                                     or recording-audio-<ts>.m4a with --no-screen)

            OUTPUT JSON:
              {"ok":true,"output":"/path/demo.mp4","seconds":10.1,"media_seconds":10.1,"screen":true,
               "frames":303,"mic":true,"system_audio":true,"tracks":[{"id":"audio.system","title":"System Audio","samples":480}]}

            EXAMPLES:
              sst record --duration 10 --mic -o demo.mp4 --json
              sst record --duration 15 --system-audio --mic "MacBook Pro Microphone" -o call.mp4 --json
              sst record --no-screen --system-audio --mic --input "BlackHole 2ch" --duration 30 -o pod.m4a --json
              sst record start --region 0,0,1280,800 --mic -o flow.mp4 --json
              sst record stop --session <id> --json
            """

        case "list":
            return """
            sst list — Inspect available capture sources, displays, windows, microphones, and TTS voices

            USAGE:
              sst list sources [--json] [--quiet]
              sst list displays [--json]
              sst list windows [--json]
              sst list mics [--json]
              sst list voices [--json]

            SUBCOMMANDS:
              sources                Single JSON summary of displays, windows_count, microphones/audio_sources,
                                     system_audio availability, and TCC permissions (matches the Mac app model)
              displays               Active displays with 1-based index, display ID, dimensions, and main flag
              windows                On-screen standard windows with ID, app, bundle_id, title, and frame
              mics                   Connected audio input devices with UID, name, default flag, and track title
              voices                 On-device macOS `say` TTS voices and locales

            EXAMPLES:
              sst list sources --json
              sst list windows --json
              sst list mics --json
            """

        case "doctor":
            return """
            sst doctor — Check macOS TCC permissions, responsible host app, displays, and audio devices

            USAGE:
              sst doctor [--request] [--json] [--quiet]

            OPTIONS:
              --request              Trigger macOS Screen Recording & Microphone permission prompts once
            """

        case "voice":
            return """
            sst voice — Record microphone-only AAC audio (.m4a)

            USAGE:
              sst voice [--duration S] [-o PATH] [--json] [--quiet]

            OPTIONS:
              --duration S           Stop after S seconds (default: wait for SIGINT up to 3600s)
              -o, --output PATH      Output .m4a path (default: ~/Movies/ScreenshotSticky/voice-<ts>.m4a)
            """

        case "say", "tts":
            return """
            sst say — Synthesize on-device TTS narration using macOS `say`

            USAGE:
              sst say "text" [--voice NAME] [--rate WPM] [-o PATH] [--json] [--quiet]
              sst say --text "text" [--voice NAME] [--rate WPM] [-o PATH] [--json]

            OPTIONS:
              --voice NAME           macOS voice name (see `sst list voices`)
              --rate WPM             Speaking rate in words per minute
              -o, --output PATH      Output .m4a path (default: ~/Movies/ScreenshotSticky/narration-<ts>.m4a)
            """

        case "title":
            return """
            sst title — Render a title or slide video clip (.mp4)

            USAGE:
              sst title --text "Headline" [--subtitle "Sub"] [--duration 3] [--size 1920x1080] [--image img.png] [-o PATH] [--json]
            """

        case "stitch":
            return """
            sst stitch — Concatenate video clips with optional narration audio

            USAGE:
              sst stitch clip1.mp4 clip2.mov ... [--audio narration.m4a] [--size 1920x1080] [-o PATH] [--json]
            """

        case "export":
            return """
            sst export — Export a YouTube-ready 1080p H.264/AAC faststart MP4

            USAGE:
              sst export input.mov [--size 1920x1080] [-o PATH] [--json]
            """

        case "probe":
            return """
            sst probe — Inspect duration, file size, and tracks of a media file

            USAGE:
              sst probe file.mp4 [--json]
            """

        case "tutorial":
            return """
            sst tutorial — Build a narrated tutorial MP4 + .srt captions + .manifest.json from a JSON script

            USAGE:
              sst tutorial script.json [-o PATH] [--size 1920x1080] [--plan] [--fallback-slides] [--json]

            OPTIONS:
              --plan                 Dry-run: validate script and report planned segments without capturing
              --fallback-slides      Replace screen segments with captioned slides if Screen Recording is unavailable
              -o, --output PATH      Output MP4 path (default: script.output or ~/Movies/ScreenshotSticky/tutorial-<ts>.mp4)
            """

        case "daemon":
            return """
            sst daemon — Manage the background per-Mac ScreenCaptureKit broker (`sstd`)

            USAGE:
              sst daemon start|stop|status [--json]

            NOTES:
              Run `sst daemon start` when multiple agents capture or record concurrently on one Mac.
              Set SST_NO_DAEMON=1 to bypass the broker for a single invocation.
            """

        case "serve":
            return """
            sst serve — Run the per-Mac ScreenCaptureKit capture broker in the foreground

            USAGE:
              sst serve
            """

        case "usage":
            return """
            sst usage — Summarize the local per-agent invocation ledger

            USAGE:
              sst usage [--agent NAME] [--since ISO8601] [--tail N] [--json]
            """

        case "sync":
            return """
            sst sync — Upload this agent's ledger lines to an optional private agent-broker

            USAGE:
              sst sync [--dry-run] [--batch 500] [--json]

            NOTES:
              No API key is required to use sst. SST_API_KEY / SST_BROKER_URL are optional and only
              needed when syncing usage to a private agent-broker.
            """

        case "version", "--version":
            return """
            sst version — Print the sst CLI version

            USAGE:
              sst version [--json]
            """

        default:
            return nil
        }
    }
}
