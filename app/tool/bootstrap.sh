#!/usr/bin/env bash
# One-time setup on macOS or Linux: generates the platform runners around lib/, then fetches
# packages and writes the app icons. Safe to run again; files that already exist are kept.
set -euo pipefail
cd "$(dirname "$0")/.."

if ! command -v flutter >/dev/null 2>&1; then
  echo "Flutter isn't installed. On macOS: brew install --cask flutter" >&2
  echo "Otherwise see https://docs.flutter.dev/get-started/install" >&2
  exit 1
fi

echo "› Generating platform folders (macos, windows, linux, android, ios)…"
flutter create --org io.github.chownyourlife --project-name noxray \
  --platforms=macos,windows,linux,android,ios .

# tray_manager and window_manager need macOS 10.15 or later.
if [[ -f macos/Podfile ]]; then
  perl -pi -e "s/platform :osx, '10\.1[0-4]'/platform :osx, '10.15'/" macos/Podfile
fi
if [[ -f macos/Runner.xcodeproj/project.pbxproj ]]; then
  perl -pi -e 's/MACOSX_DEPLOYMENT_TARGET = 10\.1[0-4];/MACOSX_DEPLOYMENT_TARGET = 10.15;/g' \
    macos/Runner.xcodeproj/project.pbxproj
fi

echo "› Fetching packages…"
flutter pub get

echo "› Writing app icons…"
dart run flutter_launcher_icons

cat <<'EOF'

Done. Next (Go has to be installed: it compiles NoDelay's Xray core):
  macOS app with the core and the helper:  bash tool/build_macos.sh --install
  Linux app with the core:                 bash tool/build_linux.sh
  Run while developing:                    bash tool/build_core.sh && flutter run -d macos
  Linux tray support needs: sudo apt install libayatana-appindicator3-dev
EOF
