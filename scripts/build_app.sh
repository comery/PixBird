#!/bin/bash
# Assemble dist/PixBird.app from the SwiftPM build product.
#
# Usage:
#   scripts/build_app.sh [debug|release] [--dmg] [--no-icon]
#
# Defaults to a release build. The bundle is ad-hoc code signed (required on Apple silicon
# for a locally built app) and stamped with the git commit count and build time.
# Pass --dmg to also produce dist/PixBird-<version>.dmg (optional; skipped with a warning
# when hdiutil cannot create a disk image in this environment).
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

CONFIG="release"
MAKE_DMG=0
NO_ICON=0
for argument in "$@"; do
  case "$argument" in
    debug|release) CONFIG="$argument" ;;
    --dmg) MAKE_DMG=1 ;;
    --no-icon) NO_ICON=1 ;;
    -h|--help)
      sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      echo "error: unknown argument: $argument" >&2
      exit 2
      ;;
  esac
done

case "$CONFIG" in
  release) PRODUCT_DIR="$BUILD_DIR/out/Products/Release" ;;
  *)       PRODUCT_DIR="$BUILD_DIR/out/Products/Debug" ;;
esac

echo "==> building PixBird ($CONFIG)"
"$ROOT/scripts/build.sh" "$CONFIG"

BINARY="$PRODUCT_DIR/PixBird"
if [[ ! -x "$BINARY" ]]; then
  echo "error: built binary not found at $BINARY" >&2
  exit 1
fi

PLIST="$ROOT/Resources/Info.plist"
if ! /usr/bin/plutil -lint "$PLIST" >/dev/null; then
  echo "error: Resources/Info.plist is not a valid property list" >&2
  /usr/bin/plutil -lint "$PLIST" >&2 || true
  exit 1
fi

VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$PLIST" 2>/dev/null || echo 1.0)"
REVISION="$(cd "$ROOT" && git rev-list --count HEAD 2>/dev/null || echo 0)"
DIRTY=""
if ! (cd "$ROOT" && git diff --quiet 2>/dev/null); then DIRTY="+dirty"; fi
BUILD_STAMP="$(/bin/date -u +%Y%m%d.%H%M%S)"
BUILD_NUMBER="$REVISION"

ICON="$ROOT/Resources/AppIcon.icns"
if [[ ! -f "$ICON" && "$NO_ICON" -eq 0 ]]; then
  echo "==> icon missing, generating Resources/AppIcon.icns"
  PYTHON="$(find_python_with_pillow || true)"
  if [[ -n "$PYTHON" ]]; then
    "$PYTHON" "$ROOT/scripts/make_icon.py" >/dev/null || {
      echo "warning: icon generation failed; continuing without an app icon" >&2
    }
  else
    echo "warning: Resources/AppIcon.icns missing and no Python+Pillow found; continuing without an icon" >&2
  fi
fi

APP="$ROOT/dist/PixBird.app"
echo "==> assembling $APP"
/bin/rm -rf "$APP"
/bin/mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

/bin/cp "$BINARY" "$APP/Contents/MacOS/PixBird"
/bin/chmod 755 "$APP/Contents/MacOS/PixBird"
/bin/cp "$PLIST" "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# SwiftPM resource bundle (neural denoiser model and any future resources).
for bundle in "$PRODUCT_DIR"/*.bundle; do
  if [[ -e "$bundle" ]]; then
    /bin/cp -R "$bundle" "$APP/Contents/Resources/"
  fi
done

if [[ -f "$ICON" && "$NO_ICON" -eq 0 ]]; then
  /bin/cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
fi

# Stamp the bundle copy (never the source Info.plist): commit count + build time.
/usr/bin/plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"
/usr/bin/plutil -replace CFBundleShortVersionString -string "$VERSION" "$APP/Contents/Info.plist"

{
  echo "PixBird $VERSION (build $BUILD_NUMBER$DIRTY)"
  echo "config    $CONFIG"
  echo "built     $BUILD_STAMP UTC"
  echo "host      $(/usr/bin/sw_vers -productVersion) $(/usr/bin/uname -m)"
  echo "commit    $(cd "$ROOT" && git rev-parse --short HEAD 2>/dev/null || echo unknown)"
} > "$APP/Contents/Resources/BuildInfo.txt"

# Ad-hoc signature: required for a locally built app on Apple silicon, and enough for
# Gatekeeper on the machine that built it.
echo "==> ad-hoc signing"
if ! /usr/bin/codesign --force --sign - --timestamp=none "$APP" 2>/dev/null; then
  echo "error: ad-hoc codesign failed" >&2
  exit 1
fi
/usr/bin/codesign --verify --strict "$APP" >/dev/null 2>&1 || {
  echo "error: built bundle failed signature verification" >&2
  exit 1
}

if [[ "$MAKE_DMG" -eq 1 ]]; then
  DMG="$ROOT/dist/PixBird-$VERSION.dmg"
  echo "==> creating $DMG (optional)"
  /bin/rm -f "$DMG"
  if command -v hdiutil >/dev/null 2>&1 && /usr/bin/hdiutil create -quiet -volname "PixBird" \
      -srcfolder "$APP" -ov -format UDZO "$DMG" >/dev/null 2>&1; then
    echo "    $DMG ($(du -h "$DMG" | cut -f1 | tr -d ' '))"
  else
    echo "warning: could not create a DMG here; the .app is ready to use" >&2
  fi
fi

SIZE="$(du -sh "$APP" | cut -f1 | tr -d ' ')"
echo ""
echo "built $APP"
echo "  version   $VERSION (build $BUILD_NUMBER$DIRTY, $CONFIG)"
echo "  size      $SIZE"
echo "  run       open \"$APP\""
