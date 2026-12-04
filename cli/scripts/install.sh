#!/usr/bin/env bash
# One-command installer for `sst` (ScreenshotSticky CLI for AI agents, macOS 14+).
# Builds a release binary and installs to /usr/local/bin (if writable) or ~/.local/bin without sudo.
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "error: sst requires macOS 14+ (ScreenCaptureKit / AVFoundation)." >&2
  exit 1
fi

if ! command -v swift >/dev/null 2>&1; then
  echo "error: Swift toolchain not found. Install Xcode or Xcode Command Line Tools (xcode-select --install)." >&2
  exit 1
fi

CLI_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

echo "Building sst (release)..." >&2
(cd "$CLI_DIR" && swift build -c release)

BIN="$CLI_DIR/.build/release/sst"
if [[ ! -x "$BIN" ]]; then
  echo "error: expected built binary at $BIN" >&2
  exit 1
fi

if [[ -n "${SST_INSTALL_DIR:-}" ]]; then
  INSTALL_DIR="$SST_INSTALL_DIR"
elif [[ -d /usr/local/bin && -w /usr/local/bin ]]; then
  INSTALL_DIR="/usr/local/bin"
else
  INSTALL_DIR="${HOME}/.local/bin"
fi

mkdir -p "$INSTALL_DIR"
DEST="$INSTALL_DIR/sst"
install -m 755 "$BIN" "$DEST"

echo "$DEST"

case ":${PATH:-}:" in
  *":$INSTALL_DIR:"*) ;;
  *)
    echo "note: add $INSTALL_DIR to your PATH (e.g. export PATH=\"$INSTALL_DIR:\$PATH\")" >&2
    ;;
esac
