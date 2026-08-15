#!/bin/bash
# Build Windows packages via electron-builder.
# On non-Windows hosts this installs deps + runs pure tests, and either
# cross-builds (if configured) or records the environment limit.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT/windows"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:${PATH:-}"

echo "→ Windows core unit tests"
npm install --no-fund --no-audit
npm test

OUT_DIR="$ROOT/windows/dist"
mkdir -p "$OUT_DIR"

if [[ "$(uname -s)" == "Linux" || "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* || "$(uname -s)" == CYGWIN* ]]; then
  echo "→ electron-builder Windows targets"
  npm run dist:ci
  ls -la "$OUT_DIR"
  exit 0
fi

if [[ "$(uname -s)" == "Darwin" ]]; then
  echo "→ Host is macOS: running electron-builder --win may require Wine; attempting CI-style pack"
  # electron-builder can produce Windows targets from mac with wine optional;
  # try and capture outcome without failing the whole repo if wine missing.
  set +e
  npm run dist:ci
  code=$?
  set -e
  if [[ $code -ne 0 ]]; then
    echo "Windows binary packaging not completed on this macOS host (exit $code)."
    echo "CI job windows-release on windows-latest builds installers."
    # Produce a source-level package zip so release branch always has a Windows artifact folder
    STAGE="$ROOT/dist/ScreenshotSticky-Windows-src"
    rm -rf "$STAGE"
    mkdir -p "$STAGE"
    cp -R package.json src renderer README.md "$STAGE/"
    (cd "$ROOT/dist" && ditto -c -k --keepParent ScreenshotSticky-Windows-src ScreenshotSticky-Windows-src.zip)
    echo "Wrote dist/ScreenshotSticky-Windows-src.zip (sources + tests; installers from CI)"
    exit 0
  fi
  ls -la "$OUT_DIR" || true
  # Copy installers up to repo dist/
  mkdir -p "$ROOT/dist"
  cp -f "$OUT_DIR"/*.exe "$ROOT/dist/" 2>/dev/null || true
  exit 0
fi

echo "Unknown host; ran tests only"
