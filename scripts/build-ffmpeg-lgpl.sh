#!/bin/bash
# Build a self-contained, LGPL-only FFmpeg helper for ScreenshotSticky.
#
# Build rules (see docs/ffmpeg-license.md):
#  - NO --enable-gpl, --enable-version3, --enable-nonfree (LGPL v2.1+ only).
#  - --disable-autodetect so Homebrew GPL libs can never leak in.
#  - Only system libs: VideoToolbox, AudioToolbox, zlib, bzlib.
#  - ffmpeg + ffprobe as static executables linking only /usr/lib and /System.
#
# Outputs (gitignored binaries):
#   Resources/Helpers/ffmpeg
#   Resources/Helpers/ffprobe
#   Resources/Licenses/FFmpeg-LGPL-2.1.txt   (verbatim COPYING.LGPLv2.1)
#   Resources/Licenses/FFmpeg-BUILD.txt      (version, sha256, configure line)
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

FFMPEG_VERSION="7.1"
FFMPEG_SHA256="40973d44970dbc83ef302b0609f2e74982be2d85916dd2ee7472d30678a7abe6"
FFMPEG_TARBALL="ffmpeg-${FFMPEG_VERSION}.tar.xz"
FFMPEG_URL="https://ffmpeg.org/releases/${FFMPEG_TARBALL}"

TMP_ROOT="${SST16_TMP_ROOT:-/Users/john/sst16-tmp}"
WORK="${TMP_ROOT}/build-ffmpeg-lgpl"
SRC="${WORK}/ffmpeg-${FFMPEG_VERSION}"
PREFIX="${WORK}/install"

HELPERS_DIR="$ROOT/Resources/Helpers"
LICENSES_DIR="$ROOT/Resources/Licenses"

mkdir -p "$TMP_ROOT" "$WORK" "$HELPERS_DIR" "$LICENSES_DIR"

echo "→ FFmpeg $FFMPEG_VERSION LGPL build"
echo "   work dir: $WORK"

# --- Download + verify ------------------------------------------------------
if [[ ! -f "$TMP_ROOT/$FFMPEG_TARBALL" ]]; then
  echo "→ Downloading $FFMPEG_URL"
  curl -sL --fail --max-time 600 -o "$TMP_ROOT/$FFMPEG_TARBALL" "$FFMPEG_URL"
fi

ACTUAL_SHA="$(sha256sum "$TMP_ROOT/$FFMPEG_TARBALL" | awk '{print $1}')"
if [[ "$ACTUAL_SHA" != "$FFMPEG_SHA256" ]]; then
  echo "✗ SHA-256 mismatch for $FFMPEG_TARBALL"
  echo "   expected: $FFMPEG_SHA256"
  echo "   actual:   $ACTUAL_SHA"
  exit 1
fi
echo "→ SHA-256 verified: $ACTUAL_SHA"

# --- Extract ----------------------------------------------------------------
if [[ ! -d "$SRC" ]]; then
  echo "→ Extracting tarball"
  tar -xJf "$TMP_ROOT/$FFMPEG_TARBALL" -C "$WORK"
fi

# --- Copy LGPL license ------------------------------------------------------
cp "$SRC/COPYING.LGPLv2.1" "$LICENSES_DIR/FFmpeg-LGPL-2.1.txt"

# --- Configure (LGPL-only, system libs only) --------------------------------
CONFIGURE_LINE=(
  ./configure
  --prefix="$PREFIX"
  --pkg-config-flags="--static"
  --extra-cflags="-mmacosx-version-min=14.0 -arch arm64 -isysroot $(xcrun --sdk macosx --show-sdk-path)"
  --extra-ldflags="-mmacosx-version-min=14.0 -arch arm64"
  --extra-ldflags="-Wl,-headerpad_max_install_names"
  --arch=arm64
  --target-os=darwin
  --cc=clang
  --disable-autodetect
  --disable-gpl
  --disable-version3
  --disable-nonfree
  --disable-doc
  --disable-ffplay
  --disable-network
  --enable-videotoolbox
  --enable-audiotoolbox
  --enable-zlib
  --enable-bzlib
  --enable-static
  --disable-shared
  --enable-small
)

echo "→ Configuring FFmpeg"
cd "$SRC"
"${CONFIGURE_LINE[@]}" > "$WORK/configure.log" 2>&1

echo "→ Building ffmpeg + ffprobe"
make -j"$(sysctl -n hw.ncpu)" > "$WORK/make.log" 2>&1
make install > "$WORK/make-install.log" 2>&1

# --- Install helper binaries ------------------------------------------------
install -m 0755 "$PREFIX/bin/ffmpeg" "$HELPERS_DIR/ffmpeg"
install -m 0755 "$PREFIX/bin/ffprobe" "$HELPERS_DIR/ffprobe"

# --- Record build metadata --------------------------------------------------
CONFIGURE_LINE_JOINED="$(IFS=' '; echo "${CONFIGURE_LINE[*]}")"
cat > "$LICENSES_DIR/FFmpeg-BUILD.txt" <<EOF
FFmpeg version: ${FFMPEG_VERSION}
Source tarball: ${FFMPEG_TARBALL}
SHA-256: ${FFMPEG_SHA256}
Configure line: ${CONFIGURE_LINE_JOINED}
Build date: $(date -u +"%Y-%m-%dT%H:%M:%SZ")
Built for: arm64 macOS 14.0+
Helper: Resources/Helpers/ffmpeg, Resources/Helpers/ffprobe (self-contained static executables)
LGPL text: Resources/Licenses/FFmpeg-LGPL-2.1.txt (verbatim COPYING.LGPLv2.1)
EOF

echo "→ FFmpeg helper installed at $HELPERS_DIR/ffmpeg"
echo "→ FFprobe helper installed at $HELPERS_DIR/ffprobe"

# --- Validation: build config must not contain GPL/nonfree ------------------
# Validate what actually shipped (the installed helper).
BUILDCONF="$("$HELPERS_DIR/ffmpeg" -buildconf 2>&1)"
if echo "$BUILDCONF" | grep -qiE 'enable-gpl|enable-version3|enable-nonfree'; then
  echo "✗ ffmpeg -buildconf contains GPL/nonfree:"
  echo "$BUILDCONF" | grep -iE 'enable-gpl|enable-version3|enable-nonfree'
  exit 1
fi
echo "✓ ffmpeg -buildconf is LGPL-only (no gpl/version3/nonfree)"

# --- Validation: otool -L must reference only /usr/lib and /System ---------
echo "→ Validating dynamic dependencies of ffmpeg helper"
NON_SYSTEM="$(otool -L "$HELPERS_DIR/ffmpeg" | awk 'NR>1 {print $1}' | grep -vE '^(/usr/lib|/System)' || true)"
if [[ -n "$NON_SYSTEM" ]]; then
  echo "✗ ffmpeg links non-system libraries:"
  echo "$NON_SYSTEM"
  exit 1
fi
echo "✓ ffmpeg links only /usr/lib and /System"

echo "✓ FFmpeg LGPL helper build complete"
