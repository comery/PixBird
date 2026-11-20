#!/bin/bash
# Generate the PixBird test assets (test-assets/generated/, git-ignored).
#
# Runs scripts/make_test_assets.py with the first Python that can import Pillow.
# If no Python has Pillow, the generator automatically uses its sips + standard-library
# fallback (sips decodes the HEIC source; no third-party packages are needed).
#
# Usage:
#   scripts/make_test_assets.sh             # generate (skip if already present)
#   scripts/make_test_assets.sh --force     # regenerate
#   scripts/make_test_assets.sh --check     # verify dimensions only
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

PYTHON="${PIXBIRD_PYTHON:-}"
if [[ -z "$PYTHON" ]]; then
  PYTHON="$(find_python_with_pillow || true)"
fi
if [[ -z "$PYTHON" ]]; then
  # The generator has a stdlib fallback, so any Python 3 works.
  PYTHON="$(find_python || true)"
fi
if [[ -z "$PYTHON" ]]; then
  echo "error: no python3 found (install Xcode Command Line Tools, or set PIXBIRD_PYTHON)" >&2
  exit 1
fi

if ! "$PYTHON" -c "import PIL" >/dev/null 2>&1; then
  echo "note: this Python has no Pillow; using the sips + stdlib fallback (approximate noise)"
fi

if [[ ! -e "$SOURCE_WALLPAPER" ]]; then
  echo "error: source wallpaper not found: $SOURCE_WALLPAPER" >&2
  echo "       pass an alternative photo with: $PYTHON scripts/make_test_assets.py --source <photo>" >&2
  exit 1
fi

"$PYTHON" "$ROOT/scripts/make_test_assets.py" "$@"

status=$?
exit $status
