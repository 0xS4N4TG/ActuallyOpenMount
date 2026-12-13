#!/usr/bin/env bash
# Builds Sealdrive.app and Sealdrive.dmg on a Mac.
#
#   scripts/build-app.sh            universal build (Apple silicon + Intel)
#   NATIVE=1 scripts/build-app.sh   this Mac's architecture only (faster)
#   VERSION=0.2.0 scripts/build-app.sh
#   SIGN_IDENTITY="Sealdrive Local" scripts/build-app.sh
#                                   sign with one self-signed certificate so
#                                   keychain prompts stop after a rebuild
#
# A universal build needs full Xcode. With only the command line tools the
# script builds for this Mac's architecture instead.
#
# Needs: Xcode command line tools (swift, codesign, iconutil, hdiutil) and Go 1.26+.
# The app is ad-hoc signed and not notarized. See docs/install.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-$(date +%Y%m%d%H%M)}"
OUT="$ROOT/build"

if [[ "$(uname)" != "Darwin" ]]; then
  echo "error: build the app on a Mac." >&2
  exit 1
fi

# Google OAuth client (Desktop app). See docs/google-setup.md.
if [[ -f "$ROOT/config/google.env" ]]; then
  # shellcheck disable=SC1091
  source "$ROOT/config/google.env"
fi
CLIENT_ID="${SEALDRIVE_GOOGLE_CLIENT_ID:-}"
CLIENT_SECRET="${SEALDRIVE_GOOGLE_CLIENT_SECRET:-}"
if [[ -z "$CLIENT_ID" || "$CLIENT_ID" == REPLACE_ME* ]]; then
  echo "warning: no Google OAuth client set. The app will build, but sign-in shows setup steps." >&2
  echo "         Copy config/google.env.example to config/google.env and fill it in." >&2
  CLIENT_ID="REPLACE_ME.apps.googleusercontent.com"
  CLIENT_SECRET="REPLACE_ME"
fi
for v in "$CLIENT_ID" "$CLIENT_SECRET"; do
  if [[ ! "$v" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "error: the Google client ID or secret has unexpected characters." >&2
    exit 1
  fi
done

rm -rf "$OUT"
mkdir -p "$OUT"

if [[ "${NATIVE:-0}" != "1" ]] && ! xcodebuild -version >/dev/null 2>&1; then
  echo "note: full Xcode not found, so building for this Mac only (NATIVE=1)." >&2
  NATIVE=1
fi
SIGN_IDENTITY="${SIGN_IDENTITY:--}"

echo "==> Building the engine (Go)"
if [[ "${NATIVE:-0}" == "1" ]]; then
  GOARCHES=("$(go env GOARCH)")
  SWIFT_ARCHS=()
else
  GOARCHES=(arm64 amd64)
  SWIFT_ARCHS=(--arch arm64 --arch x86_64)
fi
ENGINES=()
for arch in "${GOARCHES[@]}"; do
  (cd "$ROOT/engine" && CGO_ENABLED=0 GOOS=darwin GOARCH="$arch" \
    go build -trimpath -ldflags "-s -w -X main.version=$VERSION" \
    -o "$OUT/sealdrive-engine-$arch" ./cmd/sealdrive-engine)
  ENGINES+=("$OUT/sealdrive-engine-$arch")
done
lipo -create -output "$OUT/sealdrive-engine" "${ENGINES[@]}"

echo "==> Building the app (Swift)"
(cd "$ROOT/app" && swift build -c release ${SWIFT_ARCHS[@]+"${SWIFT_ARCHS[@]}"})
BIN_DIR="$(cd "$ROOT/app" && swift build -c release ${SWIFT_ARCHS[@]+"${SWIFT_ARCHS[@]}"} --show-bin-path)"

APP="$OUT/Sealdrive.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Sealdrive" "$APP/Contents/MacOS/Sealdrive"
cp "$OUT/sealdrive-engine" "$APP/Contents/MacOS/sealdrive-engine"
chmod 755 "$APP/Contents/MacOS/"*

sed -e "s|@VERSION@|$VERSION|g" \
    -e "s|@BUILD@|$BUILD_NUMBER|g" \
    -e "s|@CLIENT_ID@|$CLIENT_ID|g" \
    -e "s|@CLIENT_SECRET@|$CLIENT_SECRET|g" \
    "$ROOT/app/Info.plist.in" > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

echo "==> Making the icon"
ICONSET="$OUT/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z "$s" "$s" "$ROOT/app/Resources/AppIcon.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z "$((s * 2))" "$((s * 2))" "$ROOT/app/Resources/AppIcon.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

echo "==> Signing (ad-hoc, not notarized)"
codesign --force --sign "$SIGN_IDENTITY" "$APP/Contents/MacOS/sealdrive-engine"
codesign --force --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict "$APP"

echo "==> Making the disk image"
STAGE="$OUT/dmg"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Sealdrive" -srcfolder "$STAGE" -ov -format UDZO "$OUT/Sealdrive.dmg" >/dev/null
rm -rf "$STAGE" "$ICONSET" "$OUT"/sealdrive-engine-*

echo
echo "Done:"
echo "  $APP"
echo "  $OUT/Sealdrive.dmg"
