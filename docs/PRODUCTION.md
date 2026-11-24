# Production checklist — ScreenshotSticky 1.3.0

## App (macOS)

- [x] Developer ID Application signing (`John Mathews (L85AF3V872)`)
- [x] Hardened runtime
- [x] Apple notary **Accepted** + staple validated
- [x] Gatekeeper: `spctl -a` → **accepted** (Notarized Developer ID)
- [x] Version **1.3.0** (CFBundleVersion 8) — free 30/mo + Stripe paywall
- [x] Artifact: hosted at `/downloads/ScreenshotSticky-macOS-arm64.zip`

## App (Windows)

- [x] Electron companion with capture / sticky / studios
- [x] NSIS installer from CI (`ScreenshotSticky-Windows-*-x64.exe`)
- [x] Core unit tests (`windows/npm test`)

## Quality

- [x] In-repo Core XCTest suite (region, chrome, image export, timeline)
- [x] CI Release workflow green on `release/marketing-ready`
- [x] Feature matrix: glass chrome, A/S region, pill minimize, studios

## Distribution

- [x] GitHub repo is **private**; public downloads live on the website
- [x] Pricing page + Stripe Checkout (Plus $8 / Pro $16 / Studio $29)
- [x] Website download CTAs → `/downloads/` (not GitHub Releases)
- [x] README production install path (no public GitHub)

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
gh release upload v1.2.0 dist/ScreenshotSticky-macOS-arm64.zip --clobber
```
