# Production checklist — ScreenshotSticky 1.5.0

## App (macOS)

- [x] Developer ID Application signing (`John Mathews (L85AF3V872)`)
- [x] Hardened runtime
- [x] Apple notary **Accepted** + staple validated
- [x] Gatekeeper: `spctl -a` → **accepted** (Notarized Developer ID)
- [x] Version **1.5.0** (CFBundleVersion 13) — 14-day free hosted trial + Hosted ($5/mo) & Premium ($10/mo) Stripe paywall
- [x] Artifacts: hosted at `/downloads/ScreenshotSticky-macOS-arm64.zip` and `/downloads/ScreenshotSticky-1.5.0.dmg`

## App (Windows)

- [x] Electron companion with capture / sticky / studios
- [x] NSIS installer from CI (`ScreenshotSticky-Windows-*-x64.exe`)
- [x] Core unit tests (`windows/npm test`)

## Quality

- [x] In-repo Core XCTest suite (region, chrome, image export, timeline)
- [x] CI Release workflow green on `release/marketing-ready`
- [x] Feature matrix: glass chrome, A/S region, pill minimize, studios

## Distribution

- [x] Public MIT-licensed GitHub repo (`github.com/ascendmaui/screenshotsticky`) with free self-host path + GitHub Release `v1.5.0`
- [x] Pricing page + Stripe Checkout (Free self-host $0 / Hosted $5/mo after 14-day free trial / Premium $10/mo)
- [x] Website download CTAs → `/downloads/` + GitHub Releases
- [x] README self-host primary path + pre-built downloads and hosted plans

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
