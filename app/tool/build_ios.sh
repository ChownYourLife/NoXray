#!/usr/bin/env bash
# Build the iOS configuration preview for signing later. No Apple credentials are needed.
set -euo pipefail
cd "$(dirname "$0")/.."

flutter build ios --release --no-codesign

app=build/ios/iphoneos/Runner.app
info="$app/Info.plist"
plutil -lint "$info"
[[ "$(plutil -extract CFBundleSupportedPlatforms.0 raw -o - "$info")" == iPhoneOS ]]
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$info")" == io.github.chownyourlife.noxray ]]
for binary in Runner Frameworks/App.framework/App Frameworks/Flutter.framework/Flutter; do
  xcrun lipo -verify_arch arm64 "$app/$binary"
done
test -s "$app/Frameworks/App.framework/flutter_assets/AssetManifest.bin"

# Flutter skips IPA export with --no-codesign. Stage a fresh Payload to avoid stale files.
mkdir -p build/ios/ipa
stage=$(mktemp -d build/ios/ipa/stage.XXXXXX)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/Payload"
cp -R "$app" "$stage/Payload/"
(cd "$stage" && zip -qry NoXray-ios-unsigned.ipa Payload)
unzip -tq "$stage/NoXray-ios-unsigned.ipa"
mv "$stage/NoXray-ios-unsigned.ipa" build/ios/ipa/
shasum -a 256 build/ios/ipa/NoXray-ios-unsigned.ipa
