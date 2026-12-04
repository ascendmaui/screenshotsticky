# ScreenshotSticky for Windows

Cross-platform companion that implements the product’s primary flow:

- Floating sticky strip (clear glass) with minimize → pill
- Full-screen screenshot + region capture
- Screen recording (WebM via Chromium desktop capture)
- Sticky tiles (preview, dismiss, double-click → studio)
- **Image Studio**: pen / rect / text / crop / brightness / contrast / PNG export
- **Video Studio**: in/out trim, split markers, captions, export plan (validated timeline math)

## Develop

```bash
cd windows
npm install
npm test          # pure core unit tests (no Electron UI)
npm start         # run app (requires display)
```

## Package (Windows host or `windows-latest` CI)

```bash
cd windows
npm install
npm run dist:ci
```

Artifacts land in `windows/dist/`:

- `ScreenshotSticky-Windows-1.5.0-x64.exe` (NSIS installer)
- portable build from electron-builder

## Notes

- Capture uses Electron `desktopCapturer` + `getUserMedia` (Windows Graphics Capture under Chromium).
- macOS remains the primary ScreenCaptureKit product; this target ships the same UX loops for Windows users.
- Do not claim bit-identical feature parity with every macOS-only API (system audio mix, Carbon hotkeys).
