#!/usr/bin/env bash
# Build the device app and its Xray packet tunnel. Signing is a separate step.
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p build/ios
swiftc ios/PacketTunnel/PacketBridge.swift ios/PacketTunnelTests/PacketBridgeTests.swift -o build/ios/test-bridge
build/ios/test-bridge
bash tool/build_core.sh ios
flutter build ios --release --no-codesign

app=build/ios/iphoneos/Runner.app
info="$app/Info.plist"
plutil -lint "$info"
[[ "$(plutil -extract CFBundleSupportedPlatforms.0 raw -o - "$info")" == iPhoneOS ]]
bundle=$(plutil -extract CFBundleIdentifier raw -o - "$info")
extension="$app/PlugIns/PacketTunnel.appex"
plist="$extension/Info.plist"
plutil -lint "$plist"
[[ "$(plutil -extract CFBundleIdentifier raw -o - "$plist")" == "$bundle.PacketTunnel" ]]
[[ "$(plutil -extract NoXrayAppGroup raw -o - "$plist")" == "group.$bundle" ]]
[[ "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw -o - "$plist")" == com.apple.networkextension.packet-tunnel ]]
[[ "$(plutil -extract NSExtension.NSExtensionPrincipalClass raw -o - "$plist")" == PacketTunnel.PacketTunnelProvider ]]
for key in CFBundleShortVersionString CFBundleVersion; do
  [[ "$(plutil -extract "$key" raw -o - "$plist")" == "$(plutil -extract "$key" raw -o - "$info")" ]]
done
xcrun lipo "$extension/PacketTunnel" -verify_arch arm64
for file in geoip.dat geosite.dat LICENSE SOURCE.txt; do
  test -s "$extension/core/$file"
  cmp "build/core/ios/core/$file" "$extension/core/$file"
done
for binary in Runner Frameworks/App.framework/App Frameworks/Flutter.framework/Flutter; do
  xcrun lipo "$app/$binary" -verify_arch arm64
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
