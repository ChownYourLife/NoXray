#!/bin/bash
# Builds build/NoXray.app from source.
#
#   ./scripts/build-app.sh               build for this Mac's CPU and bundle the latest Xray core
#   ./scripts/build-app.sh --install     ...and copy the app to /Applications
#   ./scripts/build-app.sh --zip         ...and create build/NoXray-<version>.zip
#   UNIVERSAL=1 ./scripts/build-app.sh   build a universal (arm64 + x86_64) app (needs full Xcode)
#   SKIP_XRAY=1 ./scripts/build-app.sh   don't bundle Xray (download it later in Settings › Core)
#
# Behind a filter? Export a proxy for curl first, e.g.  export https_proxy=http://127.0.0.1:10809
set -eo pipefail

cd "$(dirname "$0")/.."
ROOT="$(pwd)"
APP_NAME="NoXray"
BUNDLE_ID="io.github.chownyourlife.NoXray"
VERSION="$(tr -d ' \n' < VERSION 2>/dev/null || echo 1.0.0)"
BUILD_NUMBER="$(date +%Y%m%d%H%M)"
BUILD_DIR="$ROOT/build"
APP="$BUILD_DIR/$APP_NAME.app"

INSTALL=0
ZIP=0
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --zip) ZIP=1 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

if ! command -v swift >/dev/null 2>&1; then
  echo "error: the Swift toolchain wasn't found. Install Xcode, or run: xcode-select --install" >&2
  exit 1
fi

ARCH_FLAGS=""
if [ "${UNIVERSAL:-0}" = "1" ]; then
  ARCH_FLAGS="--arch arm64 --arch x86_64"
fi

echo "==> Compiling NoXray $VERSION (release)"
# shellcheck disable=SC2086
swift build -c release $ARCH_FLAGS
# shellcheck disable=SC2086
BIN_DIR="$(swift build -c release $ARCH_FLAGS --show-bin-path)"

echo "==> Assembling $APP_NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/NoXray" "$APP/Contents/MacOS/NoXray"
cp "$BIN_DIR/NoXrayHelper" "$APP/Contents/Resources/NoXrayHelper"
chmod 755 "$APP/Contents/MacOS/NoXray" "$APP/Contents/Resources/NoXrayHelper"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>NoXray</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>NoXray</string>
    <key>CFBundleDisplayName</key><string>NoXray</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSHumanReadableCopyright</key><string>NoXray — a native Xray client for macOS</string>
</dict>
</plist>
PLIST

if [ -f "$ROOT/Resources/AppIcon.png" ] && command -v iconutil >/dev/null 2>&1; then
  echo "==> Building the app icon"
  ICONSET="$BUILD_DIR/AppIcon.iconset"
  rm -rf "$ICONSET"
  mkdir -p "$ICONSET"
  for size in 16 32 128 256 512; do
    double=$((size * 2))
    sips -z "$size" "$size" "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    sips -z "$double" "$double" "$ROOT/Resources/AppIcon.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
  done
  iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
  rm -rf "$ICONSET"
fi

if [ "${SKIP_XRAY:-0}" != "1" ]; then
  if [ "$(uname -m)" = "arm64" ]; then ASSET="Xray-macos-arm64-v8a.zip"; else ASSET="Xray-macos-64.zip"; fi
  CACHE="$BUILD_DIR/cache"
  mkdir -p "$CACHE"
  BASE="https://github.com/XTLS/Xray-core/releases/latest/download"
  if [ ! -f "$CACHE/$ASSET" ] || [ "${REFRESH_XRAY:-0}" = "1" ]; then
    echo "==> Downloading the latest Xray core ($ASSET)"
    if curl -fL --retry 3 --connect-timeout 20 -o "$CACHE/$ASSET.part" "$BASE/$ASSET"; then
      if curl -fsL --retry 3 -o "$CACHE/$ASSET.dgst" "$BASE/$ASSET.dgst"; then
        EXPECTED="$(grep -i '^SHA2-256=' "$CACHE/$ASSET.dgst" | head -n 1 | cut -d= -f2 | tr -d ' \r' | tr 'A-F' 'a-f')"
        ACTUAL="$(shasum -a 256 "$CACHE/$ASSET.part" | cut -d' ' -f1)"
        if [ -n "$EXPECTED" ] && [ "$EXPECTED" != "$ACTUAL" ]; then
          rm -f "$CACHE/$ASSET.part"
          echo "error: the Xray download doesn't match its published SHA-256. Not bundling it." >&2
          exit 1
        fi
        [ -n "$EXPECTED" ] && echo "    checksum verified"
      fi
      mv "$CACHE/$ASSET.part" "$CACHE/$ASSET"
    else
      rm -f "$CACHE/$ASSET.part"
      echo "warning: couldn't download Xray (offline or GitHub unreachable)." >&2
      echo "         The app will still build; download the core later in Settings › Core." >&2
    fi
  fi
  if [ -f "$CACHE/$ASSET" ]; then
    UNZIP_DIR="$BUILD_DIR/xray-unzip"
    rm -rf "$UNZIP_DIR"
    ditto -x -k "$CACHE/$ASSET" "$UNZIP_DIR"
    mkdir -p "$APP/Contents/Resources/core"
    cp "$UNZIP_DIR/xray" "$APP/Contents/Resources/core/xray"
    chmod 755 "$APP/Contents/Resources/core/xray"
    for dat in geoip.dat geosite.dat; do
      [ -f "$UNZIP_DIR/$dat" ] && cp "$UNZIP_DIR/$dat" "$APP/Contents/Resources/core/$dat"
    done
    rm -rf "$UNZIP_DIR"
    echo "    bundled $("$APP/Contents/Resources/core/xray" version 2>/dev/null | head -n 1)"
  fi
fi

echo "==> Signing (ad-hoc)"
codesign --force --sign - "$APP/Contents/Resources/NoXrayHelper"
if [ -f "$APP/Contents/Resources/core/xray" ]; then
  codesign --force --sign - "$APP/Contents/Resources/core/xray"
fi
codesign --force --sign - "$APP"
xattr -dr com.apple.quarantine "$APP" 2>/dev/null || true

if [ "$ZIP" = "1" ]; then
  ditto -c -k --keepParent "$APP" "$BUILD_DIR/$APP_NAME-$VERSION.zip"
  echo "==> Created build/$APP_NAME-$VERSION.zip"
fi

if [ "$INSTALL" = "1" ]; then
  if pgrep -x "$APP_NAME" >/dev/null 2>&1; then
    echo "==> Quitting the running NoXray"
    osascript -e 'tell application "NoXray" to quit' >/dev/null 2>&1 || true
    sleep 2
  fi
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" "/Applications/$APP_NAME.app"
  echo "==> Installed to /Applications/$APP_NAME.app"
  open "/Applications/$APP_NAME.app"
else
  echo "==> Done: $APP"
  echo "    Run it with:  open \"$APP\"   (or pass --install to copy it to /Applications)"
fi
