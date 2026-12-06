# Region Redact — Help

ScreenshotSticky's Region Redact tool lets you hide parts of a recording before you share it — for example a terminal pane, a browser address bar, API keys, tokens, links, or private messages.

## How it works

1. Open a saved clip in **Video Studio** and choose **Redact**.
2. Draw one or more rectangles on the frame preview.
3. For each rectangle, choose **Blur** (adjustable strength) or a **Solid box** (color fill).
4. Export. The redaction is applied to a new copy saved next to the original as `<name>-redacted.mp4`. Your original file is never overwritten.

Rectangles are stored in normalized coordinates, so they map correctly no matter what resolution the export is rendered at. The rectangles stay fixed for the whole clip — they do not follow moving content, so review the export before sharing.

## What gets redacted

- **Blur**: Gaussian blur applied inside the rectangle.
- **Solid box**: A solid color fill inside the rectangle.

Audio passes through untouched. Region Redact uses only Apple's AVFoundation — no ffmpeg is involved — so it's suitable for every build, including the Mac App Store version.

## Intended use

This feature is intended for protecting sensitive or personal information before you share a recording. Do not use it to misrepresent or conceal unlawful activity. Review the exported copy to confirm the redaction covers everything you intended.
