#!/usr/bin/env bash
# Builds NoXray.app from the Flutter project with NoDelay's Xray core and the privileged helper
# (kill switch, TUN) inside it. Usage: bash tool/build_macos.sh [--install] [--universal]
#   --install    replaces /Applications/NoXray.app and opens it.
#   --universal  builds NoXrayHelper as a universal (arm64 + x86_64) binary (also enabled via
#                NOXRAY_UNIVERSAL=1; default builds for the host architecture unless universal).
# Needs Flutter, Xcode and Go (brew install go): the core is compiled from source, see
# tool/build_core.sh and tool/xray_core.env. Set NOXRAY_SIGN_IDENTITY to sign with a Developer ID.
# Minimum supported OS: macOS 13.0 (required by Package.swift / NoXrayHelper).
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$(cd "$APP_DIR/.." && pwd)"
INSTALL=0
UNIVERSAL="${NOXRAY_UNIVERSAL:-0}"
for arg in "$@"; do
  case "$arg" in
    --install) INSTALL=1 ;;
    --universal) UNIVERSAL=1 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

if [[ ! -d "$APP_DIR/macos" ]]; then
  echo "Run tool/bootstrap.sh first." >&2
  exit 1
fi

echo "› Building NoDelay's Xray core…"
bash "$APP_DIR/tool/build_core.sh" macos
CORE="$APP_DIR/build/core/macos"
[[ -x "$CORE/xray" ]] || { echo "The core wasn't built." >&2; exit 1; }

HELPER_SWIFT_ARGS=(-c release --product NoXrayHelper)
if [[ "$UNIVERSAL" == "1" ]]; then
  echo "› Building NoXrayHelper (Swift, universal arm64 + x86_64)…"
  HELPER_SWIFT_ARGS+=(--arch arm64 --arch x86_64)
else
  echo "› Building NoXrayHelper (Swift, host arch $(uname -m))…"
fi
(cd "$REPO_DIR" && swift build "${HELPER_SWIFT_ARGS[@]}")
HELPER_BIN_DIR="$(cd "$REPO_DIR" && swift build "${HELPER_SWIFT_ARGS[@]}" --show-bin-path)"
HELPER="$HELPER_BIN_DIR/NoXrayHelper"
[[ -x "$HELPER" ]] || { echo "NoXrayHelper wasn't built at $HELPER." >&2; exit 1; }

echo "› Building the Flutter app…"
cd "$APP_DIR"
flutter build macos --release
APP="$(ls -d "$APP_DIR"/build/macos/Build/Products/Release/*.app | head -1)"

echo "› Adding the core and the helper…"
rm -rf "$APP/Contents/Resources/core"
mkdir -p "$APP/Contents/Resources/core"
for file in xray geoip.dat geosite.dat LICENSE SOURCE.txt; do
  if [[ -f "$CORE/$file" ]]; then cp "$CORE/$file" "$APP/Contents/Resources/core/$file"; fi
done
chmod 755 "$APP/Contents/Resources/core/xray"
cp "$HELPER" "$APP/Contents/Resources/NoXrayHelper"
chmod 755 "$APP/Contents/Resources/NoXrayHelper"

# Verify bundled binary architectures and minimum macOS deployment target.
verify_macho() {
  local label="$1" bin="$2" require_universal="$3"
  local archs minos
  archs="$(lipo -archs "$bin" 2>/dev/null || true)"
  minos="$(otool -l "$bin" 2>/dev/null | awk '/LC_BUILD_VERSION/{f=1} f && /minos/{print $2; f=0}' | sort -u | tr '\n' ' ' | sed 's/ $//')"
  echo "  $label: archs=[$archs] minOS=[${minos:-unknown}]"
  if [[ "$require_universal" == "1" ]]; then
    if [[ " $archs " != *" arm64 "* || " $archs " != *" x86_64 "* ]]; then
      echo "error: $label is not a universal (arm64 + x86_64) binary (found: $archs)." >&2
      exit 1
    fi
  fi
}

echo "› Verifying bundled binaries…"
APP_BIN="$APP/Contents/MacOS/NoXray"
verify_macho "NoXray" "$APP_BIN" "$UNIVERSAL"
verify_macho "xray" "$APP/Contents/Resources/core/xray" "$UNIVERSAL"
verify_macho "NoXrayHelper" "$APP/Contents/Resources/NoXrayHelper" "$UNIVERSAL"

# NOXRAY_SIGN_IDENTITY: a Developer ID identity in the keychain. Without it the app is signed ad hoc.
IDENTITY="${NOXRAY_SIGN_IDENTITY:--}"
SIGN=(codesign --force --sign "$IDENTITY")
# Notarization wants the hardened runtime and a secure timestamp on every binary.
[[ "$IDENTITY" == - ]] || SIGN+=(--options runtime --timestamp)
echo "› Signing ($IDENTITY)…"
"${SIGN[@]}" "$APP/Contents/Resources/core/xray"
"${SIGN[@]}" "$APP/Contents/Resources/NoXrayHelper"
"${SIGN[@]}" --deep --entitlements "$APP_DIR/macos/Runner/Release.entitlements" "$APP"

echo "Built: $APP"
echo "Core:  $("$APP/Contents/Resources/core/xray" version | head -1)"
if [[ $INSTALL == 1 ]]; then
  osascript -e 'tell application "NoXray" to quit' >/dev/null 2>&1 || true
  sleep 1
  rm -rf /Applications/NoXray.app
  cp -R "$APP" /Applications/NoXray.app
  open /Applications/NoXray.app
  echo "Installed to /Applications/NoXray.app"
fi
