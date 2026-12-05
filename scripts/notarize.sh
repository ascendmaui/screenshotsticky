#!/bin/bash
# Notarize a Developer ID–signed ScreenshotSticky.app and produce a stapled zip.
#
# Required environment (fail with a clear message if missing — do not invent values):
#
#   APPLE_TEAM_ID
#     10-character Team ID from Apple Developer / App Store Connect.
#
# And ONE of these auth methods:
#
#   App Store Connect API key (preferred for CI):
#     APPLE_NOTARY_KEY          Base64-encoded contents of the .p8 key file
#       — or —
#     APPLE_NOTARY_KEY_PATH     Path to an existing .p8 on disk
#     APPLE_NOTARY_KEY_ID       Key ID (e.g. AB12CD34EF)
#     APPLE_NOTARY_ISSUER       Issuer UUID from App Store Connect
#
#   Apple ID + app-specific password:
#     APPLE_ID                      Apple ID email
#     APPLE_APP_SPECIFIC_PASSWORD   App-specific password (not the account password)
#
# Optional:
#   APP_DIR   Path to .app (default: dist/ScreenshotSticky.app)
#   OUT_ZIP   Output zip path (default: dist/ScreenshotSticky-macOS-arm64.zip)
#
# Prerequisites: app must already be signed with Developer ID + hardened runtime
# (see scripts/build-app.sh with SIGN_IDENTITY="Developer ID Application: …").
#
# This script does not create or require secrets to exist in the repo; callers
# (local or CI) should skip or fail based on whether secrets are configured.

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="ScreenshotSticky"
APP_DIR="${APP_DIR:-$ROOT/dist/${APP_NAME}.app}"
OUT_ZIP="${OUT_ZIP:-$ROOT/dist/${APP_NAME}-macOS-arm64.zip}"
STAGING_DIR="$ROOT/dist/.notarize-staging"
UPLOAD_ZIP="$STAGING_DIR/${APP_NAME}-upload.zip"
KEY_FILE=""
KEY_FILE_IS_TEMP=0   # only ever delete a key file this script itself created in STAGING_DIR

cleanup() {
  # SAFETY: never delete a caller-supplied key (APPLE_NOTARY_KEY_PATH), and never
  # touch anything under an App Store Connect private_keys directory.
  if [[ "$KEY_FILE_IS_TEMP" == "1" && -n "$KEY_FILE" && -f "$KEY_FILE" \
        && "$KEY_FILE" == "$STAGING_DIR"/* && "$KEY_FILE" != *"/private_keys/"* && "$KEY_FILE" != *"/.appstoreconnect/"* ]]; then
    rm -f "$KEY_FILE"
  fi
  rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

die_missing() {
  echo "✗ Notarization aborted: missing required secrets/env."
  echo ""
  echo "  Missing: $*"
  echo ""
  echo "  Configure one of:"
  echo "    • APPLE_TEAM_ID + APPLE_NOTARY_KEY (base64 .p8) + APPLE_NOTARY_KEY_ID + APPLE_NOTARY_ISSUER"
  echo "    • APPLE_TEAM_ID + APPLE_NOTARY_KEY_PATH + APPLE_NOTARY_KEY_ID + APPLE_NOTARY_ISSUER"
  echo "    • APPLE_TEAM_ID + APPLE_ID + APPLE_APP_SPECIFIC_PASSWORD"
  echo ""
  echo "  See README (Release / notarization) and .github/workflows/release.yml comments."
  exit 1
}

if [[ ! -d "$APP_DIR" ]]; then
  echo "✗ App bundle not found: $APP_DIR"
  echo "  Build first: INSTALL_TO_APPLICATIONS=0 ./scripts/build-app.sh"
  exit 1
fi

MISSING=()
[[ -z "${APPLE_TEAM_ID:-}" ]] && MISSING+=("APPLE_TEAM_ID")

AUTH_ARGS=()
if [[ -n "${APPLE_NOTARY_KEY:-}" || -n "${APPLE_NOTARY_KEY_PATH:-}" ]]; then
  [[ -z "${APPLE_NOTARY_KEY_ID:-}" ]] && MISSING+=("APPLE_NOTARY_KEY_ID")
  [[ -z "${APPLE_NOTARY_ISSUER:-}" ]] && MISSING+=("APPLE_NOTARY_ISSUER")
  if [[ ${#MISSING[@]} -eq 0 ]]; then
    if [[ -n "${APPLE_NOTARY_KEY_PATH:-}" ]]; then
      KEY_FILE="$APPLE_NOTARY_KEY_PATH"
      if [[ ! -f "$KEY_FILE" ]]; then
        echo "✗ APPLE_NOTARY_KEY_PATH not found: $KEY_FILE"
        exit 1
      fi
    else
      mkdir -p "$STAGING_DIR"
      KEY_FILE="$STAGING_DIR/AuthKey.p8"
      KEY_FILE_IS_TEMP=1
      echo "$APPLE_NOTARY_KEY" | base64 --decode > "$KEY_FILE"
      chmod 600 "$KEY_FILE"
    fi
    AUTH_ARGS=(
      --key "$KEY_FILE"
      --key-id "$APPLE_NOTARY_KEY_ID"
      --issuer "$APPLE_NOTARY_ISSUER"
    )
  fi
elif [[ -n "${APPLE_ID:-}" ]]; then
  [[ -z "${APPLE_APP_SPECIFIC_PASSWORD:-}" ]] && MISSING+=("APPLE_APP_SPECIFIC_PASSWORD")
  if [[ ${#MISSING[@]} -eq 0 ]]; then
    AUTH_ARGS=(
      --apple-id "$APPLE_ID"
      --password "$APPLE_APP_SPECIFIC_PASSWORD"
      --team-id "$APPLE_TEAM_ID"
    )
  fi
else
  MISSING+=("APPLE_NOTARY_KEY(+KEY_ID+ISSUER) or APPLE_ID(+APPLE_APP_SPECIFIC_PASSWORD)")
fi

if [[ ${#MISSING[@]} -gt 0 ]]; then
  die_missing "${MISSING[*]}"
fi

mkdir -p "$STAGING_DIR" "$(dirname "$OUT_ZIP")"

echo "→ Creating upload zip for notarytool…"
rm -f "$UPLOAD_ZIP"
ditto -c -k --keepParent "$APP_DIR" "$UPLOAD_ZIP"

echo "→ Submitting to Apple notary service (notarytool --wait)…"
xcrun notarytool submit "$UPLOAD_ZIP" --wait "${AUTH_ARGS[@]}"

echo "→ Stapling ticket onto app…"
xcrun stapler staple "$APP_DIR"
xcrun stapler validate "$APP_DIR"

echo "→ Writing distribution zip: $OUT_ZIP"
rm -f "$OUT_ZIP"
ditto -c -k --keepParent "$APP_DIR" "$OUT_ZIP"

echo "✓ Notarized and stapled: $OUT_ZIP"
