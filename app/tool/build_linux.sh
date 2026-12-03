#!/usr/bin/env bash
# Builds NoXray for Linux with NoDelay's Xray core in the bundle (bundle/core/).
# Usage: bash tool/build_linux.sh
# Needs Flutter's Linux toolchain and Go: the core is compiled from source, see
# tool/build_core.sh and tool/xray_core.env.
set -euo pipefail
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"

case "$(uname -m)" in
  x86_64|amd64) ARCH=x64 ;;
  aarch64|arm64) ARCH=arm64 ;;
  *) echo "Unsupported CPU: $(uname -m)" >&2; exit 1 ;;
esac

if [[ ! -d "$APP_DIR/linux" ]]; then
  echo "Run tool/bootstrap.sh first." >&2
  exit 1
fi

echo "› Building NoDelay's Xray core…"
bash "$APP_DIR/tool/build_core.sh" "linux-$ARCH"
CORE="$APP_DIR/build/core/linux-$ARCH"

echo "› Building the Flutter app…"
cd "$APP_DIR"
flutter build linux --release
BUNDLE="$APP_DIR/build/linux/$ARCH/release/bundle"

echo "› Adding the core…"
rm -rf "$BUNDLE/core"
mkdir -p "$BUNDLE/core"
for file in xray geoip.dat geosite.dat LICENSE SOURCE.txt; do
  if [[ -f "$CORE/$file" ]]; then cp "$CORE/$file" "$BUNDLE/core/$file"; fi
done
chmod 755 "$BUNDLE/core/xray"

echo "Built: $BUNDLE (run ./noxray there; copy the whole folder to install it)"
echo "Core:  $("$BUNDLE/core/xray" version | head -1)"
