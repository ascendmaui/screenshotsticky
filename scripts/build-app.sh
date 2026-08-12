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
ENTITLEMENTS="$ROOT/Resources/ScreenshotSticky.entitlements"

# Default: ad-hoc sign (launches reliably without a provisioning profile).
# Optional: SIGN_IDENTITY="Developer ID Application: …" for a stable Team ID.
# Note: bare "Apple Development" identities often fail to launch (error 163)
# without an Xcode-managed provisioning profile for this bundle id.
SIGN_IDENTITY="${SIGN_IDENTITY:-}"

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

echo "→ Assembling app bundle at $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"

cp "$BIN" "$MACOS/$APP_NAME"
chmod +x "$MACOS/$APP_NAME"
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
echo -n "APPL????" > "$CONTENTS/PkgInfo"
if [[ -f "$ROOT/Resources/AppIcon.icns" ]]; then
  cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES/AppIcon.icns"
fi

echo "→ Signing…"
if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "   identity: $SIGN_IDENTITY"
  codesign --force --deep --sign "$SIGN_IDENTITY" \
    --entitlements "$ENTITLEMENTS" \
    --timestamp=none \
    "$APP_DIR"
else
  echo "   ad-hoc (path-stable under /Applications)"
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
fi

echo "✓ Built: $APP_DIR"
echo "  Also:  /Applications/${APP_NAME}.app"
echo ""
echo "Run:  open /Applications/${APP_NAME}.app"
echo "If permissions glitch after rebuild: System Settings → Privacy →"
echo "  toggle Accessibility / Screen Recording / Input Monitoring off→on once."
