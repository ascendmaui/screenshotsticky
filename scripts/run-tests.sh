#!/bin/bash
# Run unit tests with full Xcode toolchain (Command Line Tools lack XCTest).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:${PATH:-}"
if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
echo "→ swift test (ScreenshotStickyCore + app typecheck + XCTest)"
swift test "$@"
echo "→ swift test (cli / SSTCore + SSTTests)"
(cd "$ROOT/cli" && swift test)
