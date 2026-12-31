#!/usr/bin/env bash
# Exercise the native URL handler and Dart persistence in a disposable iPhone simulator.
set -euo pipefail
cd "$(dirname "$0")/.."

flutter build ios --simulator --debug
app=build/ios/iphonesimulator/Runner.app
bundle=$(plutil -extract CFBundleIdentifier raw -o - "$app/Info.plist")
phone=$(xcrun simctl list devices available --json |
  jq -er '[.devices[][] | select(.name | startswith("iPhone"))] | last.deviceTypeIdentifier')
device=$(xcrun simctl create NoXrayTest "$phone")
trap 'xcrun simctl delete "$device"' EXIT
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
data=$(xcrun simctl get_app_container "$device" "$bundle" data)
state="$data/Library/Application Support/state.json"

# Launch via a link, then open another while the app is running. Both use offline fixtures.
for name in cold warm; do
  xcrun simctl openurl "$device" "noxray://add/trojan%3A%2F%2Fpw%40$name.example%3A443%23$name"
  for attempt in {1..60}; do
    if [[ -s "$state" ]] && jq -e --arg name "$name" \
      'any(.nodes[]; .address == ($name + ".example") and .name == $name)' "$state" >/dev/null; then
      echo "Verified $name launch import"
      break
    fi
    if [[ $attempt == 60 ]]; then
      echo "No saved profile after $name launch" >&2
      xcrun simctl io "$device" screenshot build/ios/simulator.png
      xcrun simctl spawn "$device" log show --last 2m --predicate 'process == "Runner"'
      exit 1
    fi
    sleep 1
  done
done
xcrun simctl io "$device" screenshot build/ios/simulator.png
