#!/usr/bin/env bash
# Test a simulator build with a disposable iPhone. CI supplies its own freshly booted device.
set -euo pipefail
cd "$(dirname "$0")/.."

device=${1:-}
if [[ -z "$device" ]]; then
  flutter build ios --simulator --debug
  phone=$(xcrun simctl list devices available --json |
    jq -er '[.devices[][] | select(.name | startswith("iPhone"))] | last.deviceTypeIdentifier')
  device=$(xcrun simctl create NoXrayTest "$phone")
  trap 'xcrun simctl delete "$device"' EXIT
  xcrun simctl bootstatus "$device" -b
fi

app=build/ios/iphonesimulator/Runner.app
bundle=$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")
xcrun simctl install "$device" "$app"
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
state="$data/Library/Application Support/state.json"

# A fresh simulator asks “Open in NoXray?” before delivering the first URL.
# Allow only the simulator bridge to open this app's scheme on the test device.
xcrun simctl spawn "$device" defaults write com.apple.launchservices.schemeapproval \
  'com.apple.CoreSimulator.CoreSimulatorBridge-->noxray' -string "$bundle"

# Start normally, import a profile, then quit and launch via a second link.
xcrun simctl launch "$device" "$bundle"
# Allow the first Flutter frame to render before sending the warm link.
sleep 8
xcrun simctl io "$device" screenshot build/ios/simulator-dashboard.png
for name in warm cold; do
  if [[ "$name" == cold ]]; then
    xcrun simctl terminate "$device" "$bundle"
  fi
  xcrun simctl openurl "$device" "noxray://add/trojan%3A%2F%2Fpw%40$name.example%3A443%23$name"
  for attempt in {1..60}; do
    if [[ -s "$state" ]] && jq -e --arg name "$name" \
      'any(.nodes[]; .address == ($name + ".example") and .name == $name)' "$state" >/dev/null; then
      echo "Verified $name launch import"
      break
    fi
    if [[ $attempt == 60 ]]; then
      echo "No saved profile after $name launch" >&2
      xcrun simctl io "$device" screenshot "build/ios/simulator-$name.png"
      xcrun simctl spawn "$device" log show --last 2m --predicate 'process == "Runner"'
      exit 1
    fi
    sleep 1
  done
  xcrun simctl io "$device" screenshot "build/ios/simulator-$name.png"
done
