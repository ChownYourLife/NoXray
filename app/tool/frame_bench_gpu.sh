#!/usr/bin/env bash
# GPU time per frame for each frame_bench scenario, on macOS. It builds the profile app with the
# bench as its entry point (into build/, replacing any profile build there), records a Metal System
# Trace while the bench runs, and prints one line per scenario. Recording needs no admin rights.
#   bash tool/frame_bench_gpu.sh <label> [flutter build args]    results in build/frame_bench/<label>
#                                       e.g. --dart-define=FRUGAL_GPU=true for the Android/Windows path
#   python3 tool/frame_bench_gpu.py build/frame_bench/<label> "wide settings scroll"
#                                       where that scenario's GPU time goes, by render pass
# The GPU mostly stays at its lowest clock during these runs, so the times are higher than on a busy
# machine. Compare runs with each other.
set -euo pipefail
cd "$(dirname "$0")/.."
LABEL="${1:?usage: bash tool/frame_bench_gpu.sh <label> [flutter build args]}"
shift
DIR="$PWD/build/frame_bench/$LABEL"
mkdir -p "$DIR"
rm -rf "$DIR/gpu.trace" "$DIR/go" "$DIR/bench.log"
flutter build macos --profile -t tool/frame_bench.dart --dart-define=BENCH_DIR="$DIR" "$@" >"$DIR/build.log" 2>&1 ||
  { tail -30 "$DIR/build.log"; exit 1; }
APP=$(ls -d build/macos/Build/Products/Profile/*.app | head -1)
EXE="$PWD/$APP/Contents/MacOS/$(defaults read "$PWD/$APP/Contents/Info" CFBundleExecutable)"
# Started here and attached to: xctrace --launch would also open the installed NoXray, which has
# the same bundle id.
"$EXE" >"$DIR/run.log" 2>&1 &
PID=$!
sleep 6
xcrun xctrace record --template 'Metal System Trace' --output "$DIR/gpu.trace" --attach "$PID" >"$DIR/xctrace.log" 2>&1 &
XT=$!
sleep 6
touch "$DIR/go"
wait "$PID" || true
wait "$XT" || true
TABLE='/trace-toc/run[@number="1"]/data/table'
xcrun xctrace export --input "$DIR/gpu.trace" --toc >"$DIR/toc.xml"
xcrun xctrace export --input "$DIR/gpu.trace" --xpath "$TABLE[@schema=\"metal-gpu-intervals\"]" >"$DIR/gpu.xml"
xcrun xctrace export --input "$DIR/gpu.trace" --xpath "$TABLE[@schema=\"gpu-performance-state-intervals\"]" >"$DIR/pstate.xml"
python3 tool/frame_bench_gpu.py "$DIR" | tee "$DIR/summary.txt"
