#!/bin/bash
# Build PixBird with the Xcode toolchain (required for SwiftUI macros).
# Usage: scripts/build.sh [debug|release] [extra swift build flags...]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG="${1:-debug}"
if [[ "$CONFIG" == -* ]]; then CONFIG="debug"; else shift; fi

export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export SDKROOT="$DEVELOPER_DIR/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
export CLANG_MODULE_CACHE_PATH="$ROOT/.build/clang-cache"
export TMPDIR="$ROOT/.build/tmp"
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$TMPDIR"

SWIFT="$DEVELOPER_DIR/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift"
"$SWIFT" build \
  --disable-sandbox \
  --manifest-cache none \
  --cache-path "$ROOT/.build/cache" \
  --scratch-path "$ROOT/.build" \
  -c "$CONFIG" \
  "$@"
