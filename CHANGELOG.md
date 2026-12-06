# Changelog

## 1.6.0 (build 14)

### New: Region Redact (free, all plans)
- Video Studio "Redact" tool: draw rectangles on a frame preview and redact each one with Blur or a Solid box.
- Exports a copy as `<name>-redacted.mp4` beside the original; the original is never overwritten.
- Uses AVFoundation only (no ffmpeg), so it's available on every build including the Mac App Store version.

### New: Pro Tools (Premium / legacy unlimited)
- ffmpeg-powered tools gated by the BillingStore Premium entitlement: Stitch, Blur, Trim, Compress, Convert, Watermark.
- Runs through a signed, self-contained LGPL ffmpeg helper in `Contents/Helpers/`.
- Encoders: `h264_videotoolbox` / `hevc_videotoolbox` and native `aac` (no GPL codecs).

### Licensing
- ffmpeg is built LGPL-only (`--disable-gpl --disable-version3 --disable-nonfree`). See `THIRD_PARTY_LICENSES` and `Contents/Resources/Licenses/`.

### Changes
- Premium pricing changed to $4.99/month (unlimited screenshots/recordings + Pro Tools + priority support).
- Hosted remains $5/month (1,000 screenshots + 100 recordings per month).
- Bumped `CFBundleShortVersionString` to 1.6.0 and `CFBundleVersion` to 14.

## 1.5.0 (build 13)
- Hosted $5/month plan after 14-day trial; self-host free under MIT.
- Audio toggles, billing portal, and sign-in flow.
