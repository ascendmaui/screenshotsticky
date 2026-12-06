# ScreenshotSticky 1.6.0: build spec (prep only, nothing built yet)
Approved by John by voice, Dec 5 2026 5:15 PM ET. Prepared on the box 5:20 PM ET.
Base: release/1.5.0-billing @ 4138d74 (github.com/ascendmaui/screenshotsticky, private). Version 1.6.0, build 14.

## Who builds / where
- Code: Antigravity (agy) or Claude Code via NIM/OpenCode, on the M1 Max (b35aa98e) ONLY.
  Not the M1 Pro or the i9 (armed race lanes), not a Cursor cloud agent or a Grok bot.
- Before you start: the M1 Max must have more than 32 GB free (it had about 34 GB). Remove only your own DerivedData or temp output.
- Never start screen recording or streaming. Tests use ffmpeg `testsrc2`/`smptebars` synthetic clips or existing sample files only.
- New branch: feat/1.6.0-redact-ffmpeg off release/1.5.0-billing. Don't touch the race-launcher files.
  If you commit the notarize.sh key-safety patch, put it in its own commit labeled "scripts: notarize.sh key-safety" (backup copy is in ~/race-launcher/backups/).

## 1. FREE: Region Redact (saved clips)
- Video Studio > "Redact": the user draws 1 or more rectangles on a frame preview and picks Blur (strength slider) or Solid box (color) for each one. The rectangles stay fixed for the whole clip.
- Rectangles are stored in normalized 0..1 coordinates so they map correctly at any output resolution.
- Implementation: AVFoundation with AVMutableVideoComposition(asset:applyingCIFiltersWithHandler:).
  For each rectangle: CIGaussianBlur (clamped to extent, then cropped to the rect) or CIConstantColorGenerator, then composited over the source with CISourceOverCompositing.
  Audio passes through. No ffmpeg needed, so it's App Store friendly.
- Export: MP4 (H.264/AAC) next to the original as `<name>-redacted.mp4`. The original is never overwritten.
- In-app Help page (Help > Redacting sensitive content) plus docs/redaction.md, with the text below:
  > Region Redact hides parts of a recording that you choose to hide, such as a terminal pane, a browser
  > address bar, API keys, tokens, links or private messages, before you share it. Redaction is applied to
  > the exported copy; your original file is kept unchanged on your Mac. Fixed rectangles do not follow
  > moving content, so review the export before sharing. This feature is intended for protecting
  > sensitive or personal information; do not use it to misrepresent or conceal unlawful activity.
- Tests (XCTest): a 3 s testsrc2 clip with 2 rectangles. Check that the output has the same duration and dimensions, that pixel variance inside a blurred rect goes down, that a solid rect equals its color, and that pixels outside the rects are unchanged within tolerance.

## 2. PREMIUM: ffmpeg tools (paid tier, via the existing BillingStore entitlement)
- Gate: BillingStore entitlement tier == "premium" (also the legacy "unlimited"). Locked tools show the paywall sheet, which reuses the existing checkout flow.
  The server side api/entitlement.js maps the new price IDs to tier "premium".
- Tools, all running in a separate signed helper `ffmpeg` binary inside Contents/Helpers via Process, with progress parsed from `-progress pipe:1`:
  1. Stitch: concat N clips in order. Re-encode to a common size and fps (scale+pad, `concat` filter) with an option to add a crossfade (`xfade`).
  2. Post-record blur on ANY video file (mov/mp4/mkv/webm): same rectangle UI as the free tool, using the `boxblur`/`drawbox` filter graph.
  3. Trim: start/end with fast stream-copy, plus an exact re-encode option.
  4. Compress: preset quality (CRF via `h264_videotoolbox -q:v`, or `libopenh264` bitrate) plus a target file size.
  5. Convert: MP4 (H.264 VideoToolbox + AAC) and GIF (`palettegen`/`paletteuse`, fps and width options).
  6. Watermark: text (`drawtext` with a bundled OFL font) or a PNG image (`overlay`), with position and opacity.
- Encoders: use `h264_videotoolbox` / `hevc_videotoolbox` (Apple hardware, LGPL-safe) and the native `aac` encoder. NO libx264/libx265 (they're GPL).
- Tests: every tool runs against synthetic testsrc2 plus sine clips. Assert the output with ffprobe (duration, codec, size), and check that GIF output loops.

## 3. LEGAL: LGPL-only ffmpeg (see ffmpeg-license.md)
## 4. MONEY: see STRIPE-GO-LIVE.md
## 5. Ship
- Bump CFBundleShortVersionString to 1.6.0, build 14. Update CHANGELOG/release notes, docs/, website/ (features plus pricing section) and README.
- scripts/package-macos.sh then scripts/notarize.sh with the Developer ID Application identity (L85AF3V872) and notarytool using ASC key 4848BPQ54J. Then staple, and record the SHA-256.
- GitHub: push the branch, open a PR into release/1.5.0-billing, tag v1.6.0, and create a GitHub release with the notarized DMG plus notes.
- Website: screenshotsticky.vercel.app was returning 402 DEPLOYMENT_DISABLED, and its Vercel account isn't connected. Commit the site changes and report whether the site can actually be deployed.
- MAS: build materials only (see MAS-1.6.0.md). DO NOT submit.
