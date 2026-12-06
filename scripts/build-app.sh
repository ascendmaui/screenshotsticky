#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

APP_NAME="ScreenshotSticky"
BUILD_DIR="$ROOT/.build"
APP_DIR="$ROOT/dist/${APP_NAME}.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"
HELPERS="$CONTENTS/Helpers"
ENTITLEMENTS="$ROOT/Resources/ScreenshotSticky.entitlements"
HELPER_ENTITLEMENTS="$ROOT/Resources/FFmpegHelper.entitlements"
SOURCE_PLIST="$ROOT/Resources/Info.plist"

# Default: ad-hoc sign (launches reliably without a provisioning profile).
# Optional: SIGN_IDENTITY="Developer ID Application: …" for distribution.
SIGN_IDENTITY="${SIGN_IDENTITY:-}"

# Version stamping (prevents drift vs git tags):
#   APP_VERSION  → CFBundleShortVersionString (e.g. 1.1.0)
#   APP_BUILD    → CFBundleVersion (e.g. GitHub Actions run number)
# When unset, APP_VERSION is derived from an exact git tag (v*) if present.
APP_VERSION="${APP_VERSION:-}"
APP_BUILD="${APP_BUILD:-}"

resolve_version() {
  if [[ -n "$APP_VERSION" ]]; then
    return
  fi
  local tag=""
  if tag="$(git describe --tags --exact-match 2>/dev/null)"; then
    if [[ "$tag" == v* ]]; then
      APP_VERSION="${tag#v}"
      echo "→ Version from git tag: $APP_VERSION"
    fi
  fi
}

stamp_plist_versions() {
  local plist="$1"
  if [[ -z "$APP_VERSION" && -z "$APP_BUILD" ]]; then
    return
  fi
  if [[ ! -x /usr/libexec/PlistBuddy ]]; then
    echo "⚠ PlistBuddy unavailable; skipping version stamp"
    return
  fi
  if [[ -n "$APP_VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$plist"
    echo "→ Stamped CFBundleShortVersionString=$APP_VERSION"
  fi
  if [[ -n "$APP_BUILD" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD" "$plist"
    echo "→ Stamped CFBundleVersion=$APP_BUILD"
  fi
}

resolve_version

echo "→ Building $APP_NAME (release)…"
swift build -c release 2>&1

BIN="$BUILD_DIR/release/$APP_NAME"
if [[ ! -f "$BIN" ]]; then
  BIN=$(find "$BUILD_DIR" -type f -name "$APP_NAME" -path "*/release/*" ! -path "*.dSYM*" | head -1)
fi
if [[ -z "${BIN:-}" || ! -f "$BIN" ]]; then
  echo "✗ Binary not found after build"
  exit 1
fi

# --- FFmpeg helpers (LGPL) --------------------------------------------------
# The helpers are built by scripts/build-ffmpeg-lgpl.sh into Resources/Helpers/.
# They are gitignored binaries; fail loudly if missing so the app never ships
# without the Pro Tools ffmpeg/ffprobe binaries.
HELPERS_SRC="$ROOT/Resources/Helpers"
for helper in ffmpeg ffprobe; do
  if [[ ! -x "$HELPERS_SRC/$helper" ]]; then
    echo "✗ Missing $HELPERS_SRC/$helper — Pro Tools cannot ship without it."
    echo "  Run: scripts/build-ffmpeg-lgpl.sh  (builds ffmpeg + ffprobe into Resources/Helpers/)"
    exit 1
  fi
done

# Codesign the helpers (hardened runtime, same identity, timestamp) BEFORE signing the app.
sign_helper() {
  local helper="$1"
  if [[ -n "$SIGN_IDENTITY" ]]; then
    if [[ "$SIGN_IDENTITY" == "Developer ID"* ]]; then
      codesign --force \
        --options runtime \
        --timestamp \
        --sign "$SIGN_IDENTITY" \
        --entitlements "$HELPER_ENTITLEMENTS" \
        "$helper"
    else
      codesign --force --sign "$SIGN_IDENTITY" \
        --entitlements "$HELPER_ENTITLEMENTS" \
        --timestamp=none \
        "$helper"
    fi
  else
    codesign --force --sign - \
      --entitlements "$HELPER_ENTITLEMENTS" \
      "$helper"
  fi
}

echo "→ Assembling app bundle at $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES" "$HELPERS"

cp "$BIN" "$MACOS/$APP_NAME"
chmod +x "$MACOS/$APP_NAME"
cp "$SOURCE_PLIST" "$CONTENTS/Info.plist"
stamp_plist_versions "$CONTENTS/Info.plist"
echo -n "APPL????" > "$CONTENTS/PkgInfo"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi

echo "→ Copying FFmpeg helpers into Contents/Helpers/"
install -m 0755 "$HELPERS_SRC/ffmpeg" "$HELPERS/ffmpeg"
install -m 0755 "$HELPERS_SRC/ffprobe" "$HELPERS/ffprobe"

echo "→ Copying third-party licenses into Contents/Resources/"
LICENSES_SRC="$ROOT/Resources/Licenses"
if [[ -d "$LICENSES_SRC" ]]; then
  mkdir -p "$RESOURCES/Licenses"
  cp "$LICENSES_SRC/FFmpeg-LGPL-2.1.txt" "$RESOURCES/Licenses/FFmpeg-LGPL-2.1.txt" 2>/dev/null || true
  cp "$LICENSES_SRC/FFmpeg-BUILD.txt" "$RESOURCES/Licenses/FFmpeg-BUILD.txt" 2>/dev/null || true
fi
if [[ -f "$ROOT/THIRD_PARTY_LICENSES" ]]; then
  cp "$ROOT/THIRD_PARTY_LICENSES" "$RESOURCES/THIRD_PARTY_LICENSES"
fi

echo "→ Codesigning ffmpeg helpers"
sign_helper "$HELPERS/ffmpeg"
sign_helper "$HELPERS/ffprobe"

echo "→ Signing app bundle…"
if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "   identity: $SIGN_IDENTITY"
  # Developer ID distribution requires hardened runtime + Apple timestamp for notarization.
  if [[ "$SIGN_IDENTITY" == "Developer ID"* ]]; then
    codesign --force --deep \
      --options runtime \
      --timestamp \
      --sign "$SIGN_IDENTITY" \
      --entitlements "$ENTITLEMENTS" \
      "$APP_DIR"
  else
    codesign --force --deep --sign "$SIGN_IDENTITY" \
      --entitlements "$ENTITLEMENTS" \
      --timestamp=none \
      "$APP_DIR"
  fi
else
  echo "   ad-hoc (local development; not for distribution)"
  codesign --force --deep --sign - \
    --entitlements "$ENTITLEMENTS" \
    "$APP_DIR"
fi

codesign --verify --verbose=2 "$APP_DIR" 2>&1 || true
xattr -cr "$APP_DIR" 2>/dev/null || true

# Install to /Applications for a stable path (helps TCC recognize the app)
if [[ "${INSTALL_TO_APPLICATIONS:-1}" == "1" ]]; then
  echo "→ Installing to /Applications/${APP_NAME}.app"
  # Replace in place when possible to preserve Finder/TCC path association
  if [[ -d "/Applications/${APP_NAME}.app" ]]; then
    rm -rf "/Applications/${APP_NAME}.app"
  fi
  cp -R "$APP_DIR" "/Applications/${APP_NAME}.app"
  xattr -cr "/Applications/${APP_NAME}.app" 2>/dev/null || true
  echo "✓ Built: $APP_DIR"
  echo "  Also:  /Applications/${APP_NAME}.app"
  echo ""
  echo "Run:  open /Applications/${APP_NAME}.app"
else
  echo "✓ Built: $APP_DIR"
  echo ""
  echo "Run:  open $APP_DIR"
fi

echo "If permissions glitch after rebuild: System Settings → Privacy →"
echo "  toggle Accessibility / Screen Recording / Input Monitoring off→on once."
