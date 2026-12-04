#!/bin/bash
# Build macOS app and produce dist/ScreenshotSticky-macOS-arm64.zip
# Optional notarization when Apple secrets are present.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:${PATH:-}"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export INSTALL_TO_APPLICATIONS="${INSTALL_TO_APPLICATIONS:-0}"
export APP_VERSION="${APP_VERSION:-1.5.0}"
export APP_BUILD="${APP_BUILD:-12}"

APP_NAME="ScreenshotSticky"
APP_DIR="$ROOT/dist/${APP_NAME}.app"
OUT_ZIP="$ROOT/dist/${APP_NAME}-macOS-arm64.zip"

echo "→ package-macos: build"
chmod +x scripts/build-app.sh scripts/notarize.sh
./scripts/build-app.sh

if [[ ! -d "$APP_DIR" ]]; then
  echo "✗ missing $APP_DIR"
  exit 1
fi

# Prefer notarize when secrets exist; otherwise zip ad-hoc build.
if [[ -n "${APPLE_TEAM_ID:-}" ]] && {
     [[ -n "${APPLE_NOTARY_KEY:-}" || -n "${APPLE_NOTARY_KEY_PATH:-}" ]] ||
     [[ -n "${APPLE_ID:-}" && -n "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]]
   }; then
  echo "→ package-macos: notarize (secrets present)"
  ./scripts/notarize.sh
else
  echo "→ package-macos: secrets absent — zipping ad-hoc/Developer-ID-ready app"
  rm -f "$OUT_ZIP"
  ditto -c -k --keepParent "$APP_DIR" "$OUT_ZIP"
fi

echo "✓ package: $OUT_ZIP"
ls -lh "$OUT_ZIP" "$APP_DIR"
