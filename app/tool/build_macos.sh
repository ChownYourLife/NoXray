#!/usr/bin/env bash
# Builds NoXray.app from the Flutter project with NoDelay's Xray core and the privileged helper
# (kill switch, TUN) inside it. Usage: bash tool/build_macos.sh [--install]
#   --install  replaces /Applications/NoXray.app and opens it.
# Needs Flutter, Xcode and Go (brew install go): the core is compiled from source, see
# tool/build_core.sh and tool/xray_core.env.
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REPO_DIR="$(cd "$APP_DIR/.." && pwd)"
INSTALL=0
[[ "${1:-}" == "--install" ]] && INSTALL=1

if [[ ! -d "$APP_DIR/macos" ]]; then
  echo "Run tool/bootstrap.sh first." >&2
  exit 1
fi

echo "› Building NoDelay's Xray core…"
bash "$APP_DIR/tool/build_core.sh" macos
CORE="$APP_DIR/build/core/macos"
[[ -x "$CORE/xray" ]] || { echo "The core wasn't built." >&2; exit 1; }

echo "› Building NoXrayHelper (Swift)…"
(cd "$REPO_DIR" && swift build -c release --product NoXrayHelper)
HELPER="$REPO_DIR/.build/release/NoXrayHelper"
[[ -x "$HELPER" ]] || { echo "NoXrayHelper wasn't built." >&2; exit 1; }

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

echo "› Signing (ad hoc)…"
codesign --force --sign - "$APP/Contents/Resources/core/xray"
codesign --force --sign - "$APP/Contents/Resources/NoXrayHelper"
codesign --force --deep --sign - "$APP"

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
