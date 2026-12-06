# Pro Tools — ffmpeg-powered video tools (Premium)

ScreenshotSticky Pro Tools require a **Premium** (or legacy **unlimited**) subscription. They run through a separate, signed `ffmpeg` helper binary bundled inside the app (`Contents/Helpers/ffmpeg`), invoked via `Process`. Progress is streamed from ffmpeg's `-progress pipe:1` output.

## Available tools

| Tool | What it does |
|------|-------------|
| **Stitch** | Concatenate N clips in order, re-encoded to a common size/fps, with optional crossfade. |
| **Blur** | Post-record blur or solid-box redaction on any video file (mov/mp4/mkv/webm). |
| **Trim** | Fast stream-copy trim, plus an exact re-encode trim option. |
| **Compress** | CRF or bitrate-constrained compression, with optional target file size. |
| **Convert** | MP4 (H.264 via VideoToolbox + AAC) or GIF (palettegen/paletteuse). |
| **Watermark** | Text (`drawtext` with a bundled OFL font) or PNG image overlay, with position and opacity. |

## Encoding

All video encoding uses Apple hardware encoders (`h264_videotoolbox` / `hevc_videotoolbox`) and the native `aac` encoder. ScreenshotSticky does **not** use libx264, libx265, or any other GPL-licensed codec — the ffmpeg helper is built LGPL-only (see `docs/ffmpeg-license.md`).

## Licensing

The bundled ffmpeg is built with `--disable-gpl --disable-version3 --disable-nonfree` and is distributed under the LGPL v2.1-or-later. The full license text, the exact ffmpeg version/commit/configure line, and a source offer are in `THIRD_PARTY_LICENSES` and `Contents/Resources/Licenses/`.

## Access

Pro Tools are gated by your BillingStore entitlement. If your plan doesn't include Pro Tools, opening a locked tool shows the paywall sheet, which reuses the existing Hosted/Premium checkout flow.
