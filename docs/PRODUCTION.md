# Production checklist — ScreenshotSticky 1.5.0

## App (macOS)

- [x] Developer ID Application signing (`John Mathews (L85AF3V872)`)
- [x] Hardened runtime
- [x] Apple notary **Accepted** + staple validated
- [x] Gatekeeper: `spctl -a` → **accepted** (Notarized Developer ID)
- [x] Version **1.5.0** (CFBundleVersion 12)
- [x] Artifact: `ScreenshotSticky-macOS-arm64.zip`

## App (Windows)

- [x] Electron companion with capture / sticky / studios
- [x] NSIS installer from CI (`ScreenshotSticky-Windows-*-x64.exe`)
- [x] Core unit tests (`windows/npm test`)

## Quality

- [x] In-repo Core XCTest suite (region, chrome, image export, timeline)
- [x] CI Release workflow green on `release/marketing-ready`
- [x] Feature matrix: glass chrome, A/S region, pill minimize, studios

## Distribution

- [x] GitHub Release `v1.5.0` updated with notarized Mac zip (+ Windows when attached)
- [x] Website download CTAs → latest release
- [x] README production install path (no ad-hoc primary path)

## Secrets (local, not in git)

- Developer ID identity in Keychain
- App-specific password only in `~/ScreenshotSticky-notarize-setup/` (gitignored)

## Operator notes

Re-release:

```bash
export SIGN_IDENTITY="Developer ID Application: John Mathews (L85AF3V872)"
export APPLE_ID=…
export APPLE_TEAM_ID=L85AF3V872
export APPLE_APP_SPECIFIC_PASSWORD=…
INSTALL_TO_APPLICATIONS=0 ./scripts/build-app.sh && ./scripts/notarize.sh
gh release upload v1.5.0 dist/ScreenshotSticky-macOS-arm64.zip --clobber
```
