#!/usr/bin/env bash
# Builds NoDelay's Xray core from source: the fork and commit pinned in tool/xray_core.env,
# compiled the same way as on the NoDelay servers, plus NoXray's own Tailscale outbound (core/).
# NoXray ships only this core.
#
# Usage: bash tool/build_core.sh [--force] [target ...]
#   targets: macos (universal arm64 + x86_64, needs a Mac), windows-x64, windows-arm64,
#            linux-x64, linux-arm64, android (libxray.so for arm64-v8a, armeabi-v7a and
#            x86_64; needs the Android NDK), ios (arm64 devices, needs Xcode), or
#            the groups windows, linux, all.
#            Default: this computer's platform.
#   --force  rebuild even when the output already matches the pinned commit, and download the
#            geo files again.
#
# Output: build/core/<target>/ with xray (xray.exe and wxray.exe on Windows), geoip.dat,
# geosite.dat, LICENSE and SOURCE.txt. tool/build_macos.sh and tool/build_linux.sh put that folder
# inside the app; `flutter run` finds it there by itself. Android: build/core/android/jniLibs/<abi>/
# libxray.so (the core with android/xray/bridge.go) and build/core/android/assets/core/ (the rest), which the Gradle build packs into the APK.
# iOS: build/core/ios/libxray.a and build/core/ios/core/ for the packet tunnel extension.
#
# Environment:
#   XRAY_SRC=/path/to/Xray-core  build that checkout as it is (core development) instead of
#                                fetching the pinned commit
#   XRAY_REPO, XRAY_COMMIT       override tool/xray_core.env
#   GOTOOLCHAIN=go1.27.5         compile with exactly this Go version
#   GOPROXY                      if Go can't download modules from where you are
#   ANDROID_NDK_HOME             the Android NDK (otherwise the newest in $ANDROID_HOME/ndk/)
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_ROOT="$APP_DIR/build/core"
FORCE=0
TARGETS=()

fail() { echo "build_core: $*" >&2; exit 1; }

for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,/^set -/ { /^#/p; }' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    macos|windows-x64|windows-arm64|linux-x64|linux-arm64|android|ios) TARGETS+=("$arg") ;;
    windows) TARGETS+=(windows-x64 windows-arm64) ;;
    linux) TARGETS+=(linux-x64 linux-arm64) ;;
    all) TARGETS+=(macos windows-x64 windows-arm64 linux-x64 linux-arm64 android ios) ;;
    *) fail "unknown target '$arg' (see --help)" ;;
  esac
done

host_target() {
  local arch
  case "$(uname -m)" in
    x86_64|amd64) arch=x64 ;;
    arm64|aarch64) arch=arm64 ;;
    *) fail "unsupported CPU $(uname -m)" ;;
  esac
  case "$(uname -s)" in
    Darwin) echo macos ;;
    Linux) echo "linux-$arch" ;;
    MINGW*|MSYS*|CYGWIN*) echo "windows-$arch" ;;
    *) fail "unsupported system $(uname -s)" ;;
  esac
}
HOST="$(host_target)"
[[ ${#TARGETS[@]} -gt 0 ]] || TARGETS=("$HOST")
if [[ " ${TARGETS[*]} " == *" ios "* && "$HOST" != macos ]]; then
  fail "the iOS core requires a Mac with Xcode and the iPhoneOS SDK."
fi

command -v git >/dev/null 2>&1 || fail "git isn't installed."
if ! command -v go >/dev/null 2>&1; then
  echo "Go isn't installed. It compiles the core." >&2
  echo "  macOS: brew install go    Linux: https://go.dev/doc/install" >&2
  exit 1
fi
GO_MINOR="$(go env GOVERSION | sed -n 's/^go1\.\([0-9][0-9]*\).*/\1/p')"
if [[ -z "$GO_MINOR" || "$GO_MINOR" -lt 21 ]]; then
  fail "Go 1.21 or newer is needed (it then fetches the exact Go version the core asks for). Found: $(go env GOVERSION)"
fi

# --- Source -------------------------------------------------------------------------------------

pin() { sed -n "s/^$1=//p" "$APP_DIR/tool/xray_core.env" | tail -1 | tr -d '\r[:space:]'; }
sha256_of() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi
}

REPO="${XRAY_REPO:-$(pin XRAY_REPO)}"
COMMIT="${XRAY_COMMIT:-$(pin XRAY_COMMIT)}"

if [[ -n "${XRAY_SRC:-}" ]]; then
  SRC="$(cd "$XRAY_SRC" && pwd)"
  [[ -f "$SRC/go.mod" && -d "$SRC/main" ]] || fail "$SRC doesn't look like an Xray-core checkout."
  COMMIT="$(git -C "$SRC" rev-parse HEAD 2>/dev/null || echo unknown)"
  BUILD="${COMMIT:0:7}"
  if [[ -n "$(git -C "$SRC" status --porcelain 2>/dev/null)" ]]; then BUILD="$BUILD-dirty"; fi
  STAMP="" # a working tree can change without a new commit: always rebuild
  echo "› Using the local core source in $SRC ($BUILD)"
else
  [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "XRAY_COMMIT has to be a full 40-character commit hash (got '$COMMIT')."
  SRC="$APP_DIR/build/xray-src"
  BUILD="${COMMIT:0:7}"
  if [[ ! -d "$SRC/.git" ]]; then
    mkdir -p "$SRC"
    git init -q "$SRC"
    git -C "$SRC" remote add origin "$REPO"
  fi
  git -C "$SRC" remote set-url origin "$REPO"
  if ! git -C "$SRC" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
    echo "› Fetching NoDelay's Xray core at ${COMMIT:0:7} from ${REPO}…"
    git -C "$SRC" fetch -q --depth 1 origin "$COMMIT" || fail "couldn't fetch $COMMIT from $REPO."
  fi
  git -C "$SRC" -c advice.detachedHead=false checkout -q --force "$COMMIT"
  git -C "$SRC" clean -qfdx
  [[ "$(git -C "$SRC" rev-parse HEAD)" == "$COMMIT" ]] || fail "the checkout isn't at $COMMIT."
fi

export CGO_ENABLED=0 GOWORK=off GOFLAGS="${GOFLAGS:-}"
NEED_GO="$(sed -n 's/^go \([0-9][0-9.]*\).*/\1/p' "$SRC/go.mod" | head -1)"
download_hint() {
  echo "This core needs Go ${NEED_GO:-(see go.mod)} or newer; you have $(go env GOVERSION), and Go downloads a newer one by itself." >&2
  echo "If that download or the module downloads failed, install a newer Go (brew upgrade go), set GOPROXY" >&2
  echo "(for example GOPROXY=https://goproxy.io,direct), or connect through a proxy first." >&2
}

# The packet tunnel extension uses the pinned core without the Tailscale
# overlay. Keep the original module flags for mixed builds ('all').
CORE_GOFLAGS="$GOFLAGS"
if [[ "${TARGETS[*]}" != ios ]]; then
  source "$APP_DIR/tool/overlay.sh"
  OWN_HASH="$(cd "$APP_DIR/core" && while read -r file; do cat "$file"; done <<< "$OWN_FILES" | sha256_of /dev/stdin)"
fi

MODULE="$(cd "$SRC" && go list -m)" || { download_hint; fail "Go couldn't prepare the build."; }
GO_VERSION="$(cd "$SRC" && go env GOVERSION)"
[[ -n "${XRAY_SRC:-}" ]] || STAMP="$REPO@$COMMIT $GO_VERSION"
if [[ -n "$STAMP" && "${TARGETS[*]}" != ios ]]; then STAMP="$STAMP $TAILSCALE own:$OWN_HASH"; fi

go_build() { # output goos goarch [extra linker flags] [package] [extra go build flags...]
  local out="$1" goos="$2" goarch="$3" extra="${4:-}" pkg="${5:-./main}"
  echo "  $goos/$goarch → ${out#"$APP_DIR"/}"
  (cd "$SRC" && GOOS="$goos" GOARCH="$goarch" go build -trimpath -buildvcs=false "${@:6}" \
    -ldflags="-s -w -buildid= $extra -X $MODULE/core.build=$BUILD" -o "$out" "$pkg") || {
    download_hint
    fail "the build for $goos/$goarch failed."
  }
}

# --- Geo files ----------------------------------------------------------------------------------

GEO_DIR="$OUT_ROOT/geo"
GEO_BASE="https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download"

fetch_geo() {
  mkdir -p "$GEO_DIR"
  local file
  for file in geoip.dat geosite.dat; do
    local target="$GEO_DIR/$file"
    if [[ $FORCE == 0 && -s "$target" && -z "$(find "$target" -mtime +7 2>/dev/null)" ]]; then continue; fi
    echo "› Downloading $file (Loyalsoldier)…"
    if ! curl -fsSL --retry 3 -o "$target.new" "$GEO_BASE/$file"; then
      rm -f "$target.new"
      echo "  Couldn't download $file. The app can download it later (Settings › Xray core › Geo files)." >&2
      continue
    fi
    if curl -fsSL --retry 3 -o "$target.sha256sum" "$GEO_BASE/$file.sha256sum" 2>/dev/null; then
      local expected actual
      expected="$(cut -d' ' -f1 < "$target.sha256sum" | tr -d '\r\n')"
      actual="$(sha256_of "$target.new")"
      rm -f "$target.sha256sum"
      [[ "$expected" == "$actual" ]] || { rm -f "$target.new"; fail "$file doesn't match its published SHA-256."; }
    fi
    mv "$target.new" "$target"
  done
}

# --- Build --------------------------------------------------------------------------------------

package() { # folder: the extras every target ships with the binary
  local dir="$1"
  cp "$SRC/LICENSE" "$dir/LICENSE"
  cat > "$dir/SOURCE.txt" <<EOF
NoDelay's Xray core, licensed under the Mozilla Public License 2.0 (see LICENSE).
Source code: ${REPO%.git} at commit $COMMIT
EOF
  if [[ "$target" == ios ]]; then
    cat >> "$dir/SOURCE.txt" <<EOF
Built with $GO_VERSION: GOOS=ios GOARCH=arm64 CGO_ENABLED=1 go build -buildmode=c-archive -overlay=app/build/core/ios/overlay/overlay.json -trimpath -buildvcs=false -ldflags="-s -w -buildid= -X $MODULE/core.build=$BUILD" app/ios/xray/bridge.go
Local modification: app/ios/xray/overlay.go patches proxy/tun/tun_darwin.go to drop packets on socket-pair ENOBUFS (patched SHA-256 $ios_tun_hash).
Bridge and build script: https://github.com/ChownYourLife/NoXray (app/ios/xray, app/tool/build_core.sh)
Geo files: $GEO_BASE
EOF
  else
    cat >> "$dir/SOURCE.txt" <<EOF
Built with $GO_VERSION: CGO_ENABLED=0 go build -trimpath -buildvcs=false -tags=ts_omit_logtail -ldflags="-s -w -buildid= -X $MODULE/core.build=$BUILD" ./main
It also contains NoXray's Tailscale outbound (https://github.com/ChownYourLife/NoXray, app/core) and $TAILSCALE, under this license:

EOF
    cat "$(cd "$SRC" && go list -m -f '{{.Dir}}' tailscale.com)/LICENSE" >> "$dir/SOURCE.txt"
  fi
  local file
  for file in geoip.dat geosite.dat; do
    if [[ -s "$GEO_DIR/$file" ]]; then cp "$GEO_DIR/$file" "$dir/$file"; fi
  done
  if [[ -n "$STAMP" ]]; then echo "$STAMP" > "$dir/.stamp"; else rm -f "$dir/.stamp"; fi
}

up_to_date() { # folder executable
  [[ $FORCE == 0 && -n "$STAMP" && -x "$1/$2" && -f "$1/.stamp" && "$(cat "$1/.stamp")" == "$STAMP" ]]
}

android_ndk() {
  local ndk="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-${ANDROID_NDK_LATEST_HOME:-}}}"
  if [[ -z "$ndk" ]]; then
    local sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
    ndk="$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1)"
    [[ -n "$ndk" ]] || ndk=/opt/homebrew/share/android-ndk
  fi
  local bin
  bin="$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin 2>/dev/null | head -1)"
  [[ -n "$bin" ]] || fail "the Android NDK wasn't found. Install it (Android Studio › SDK Manager › NDK, or brew install --cask android-ndk) or set ANDROID_NDK_HOME."
  echo "$bin"
}

fetch_geo

BASE_STAMP="$STAMP"
for target in "${TARGETS[@]}"; do
  dir="$OUT_ROOT/$target"
  STAMP="$BASE_STAMP"
  case "$target" in
    macos)
      if up_to_date "$dir" xray; then echo "› $target: already built from ${COMMIT:0:7}"; package "$dir"; continue; fi
      [[ "$(uname -s)" == Darwin ]] || fail "the macOS core is built on a Mac (it needs lipo for the universal binary)."
      echo "› Building the core for ${target}…"
      mkdir -p "$dir"
      tmp="$(mktemp -d)"
      go_build "$tmp/xray-arm64" darwin arm64
      go_build "$tmp/xray-amd64" darwin amd64
      lipo -create -output "$dir/xray" "$tmp/xray-arm64" "$tmp/xray-amd64"
      rm -rf "$tmp"
      chmod 755 "$dir/xray"
      ;;
    windows-x64|windows-arm64)
      if up_to_date "$dir" xray.exe; then echo "› $target: already built from ${COMMIT:0:7}"; package "$dir"; continue; fi
      goarch=amd64; [[ "$target" == windows-arm64 ]] && goarch=arm64
      echo "› Building the core for ${target}…"
      mkdir -p "$dir"
      go_build "$dir/xray.exe" windows "$goarch"
      go_build "$dir/wxray.exe" windows "$goarch" "-H windowsgui" # no console window
      ;;
    linux-x64|linux-arm64)
      if up_to_date "$dir" xray; then echo "› $target: already built from ${COMMIT:0:7}"; package "$dir"; continue; fi
      goarch=amd64; [[ "$target" == linux-arm64 ]] && goarch=arm64
      echo "› Building the core for ${target}…"
      mkdir -p "$dir"
      go_build "$dir/xray" linux "$goarch"
      chmod 755 "$dir/xray"
      ;;
    ios)
      [[ -s "$GEO_DIR/geoip.dat" && -s "$GEO_DIR/geosite.dat" ]] || fail "the packet tunnel needs both bundled geo files."
      bridge="$APP_DIR/ios/xray/bridge.go"
      sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
      cc="$(xcrun --sdk iphoneos --find clang)"
      flags="-arch arm64 -isysroot \"$sdk\" -miphoneos-version-min=15.0"
      mkdir -p "$dir/overlay"
      ios_overlay="$dir/overlay/overlay.json"
      (cd "$SRC" && GOFLAGS="$CORE_GOFLAGS" go run "$APP_DIR/ios/xray/overlay.go" "$SRC" "$dir/overlay") > "$ios_overlay"
      ios_tun_hash="$(sha256_of "$dir/overlay/tun_darwin.go")"
      [[ -z "$STAMP" ]] || STAMP="$STAMP bridge:$(sha256_of "$bridge") tun:$ios_tun_hash sdk:$sdk $flags"
      # The Mac and the iPhone share Xray's Darwin TUN implementation.
      (cd "$SRC" && GOFLAGS="$CORE_GOFLAGS" CGO_ENABLED=1 go test -overlay="$ios_overlay" "$bridge" "$APP_DIR/ios/xray/bridge_test.go")
      if [[ $FORCE == 0 && -n "$STAMP" && -s "$dir/libxray.a" && -f "$dir/core/.stamp" && "$(cat "$dir/core/.stamp")" == "$STAMP" ]]; then
        echo "› $target: already built from ${COMMIT:0:7}"
      else
        GOFLAGS="$CORE_GOFLAGS" CGO_ENABLED=1 CC="$cc" CGO_CFLAGS="$flags" CGO_LDFLAGS="$flags" \
          go_build "$dir/libxray.a" ios arm64 "" "$bridge" -buildmode=c-archive -overlay="$ios_overlay"
      fi
      dir="$dir/core"
      mkdir -p "$dir"
      ;;
    android)
      # The bridge is part of what's built, so its contents go into the stamp.
      bridge="$APP_DIR/android/xray/bridge.go"
      [[ -z "$STAMP" ]] || STAMP="$STAMP bridge:$(sha256_of "$bridge")"
      libs="$dir/jniLibs"
      if [[ $FORCE == 0 && -n "$STAMP" && -f "$dir/assets/core/.stamp" && "$(cat "$dir/assets/core/.stamp")" == "$STAMP" ]]; then
        echo "› $target: already built from ${COMMIT:0:7}"; package "$dir/assets/core"; continue
      fi
      ndk_bin="$(android_ndk)"
      echo "› Building the core for ${target}…"
      rm -rf "$libs"
      # cgo won't build from an -overlay folder, so the bridge sits in the checkout while it builds.
      mkdir -p "$SRC/noxray_android"
      cp "$bridge" "$SRC/noxray_android/"
      trap 'rm -rf "$SRC/noxray_android"' EXIT
      for abi in arm64-v8a armeabi-v7a x86_64; do
        case "$abi" in
          arm64-v8a) goarch=arm64 cc=aarch64-linux-android21-clang ;;
          armeabi-v7a) goarch=arm cc=armv7a-linux-androideabi21-clang ;;
          x86_64) goarch=amd64 cc=x86_64-linux-android21-clang ;;
        esac
        mkdir -p "$libs/$abi"
        # 16 KB pages: Android 15 devices and Google Play need the library aligned for them.
        # -checklinkname=0: wlynxg/anet (interface lookups on Android) links to net internals.
        CGO_ENABLED=1 GOARM=7 CC="$ndk_bin/$cc" go_build "$libs/$abi/libxray.so" android "$goarch" \
          "-checklinkname=0 -extldflags=-Wl,-z,max-page-size=16384" ./noxray_android -buildmode=c-shared
        rm -f "$libs/$abi/libxray.h"
      done
      rm -rf "$SRC/noxray_android"
      dir="$dir/assets/core"
      mkdir -p "$dir"
      ;;
  esac
  package "$dir"
  if [[ "$target" == "$HOST" ]]; then
    exe="$dir/xray"; [[ "$target" == windows-* ]] && exe="$dir/xray.exe"
    # sed, not head: head can exit before xray's second line, and its SIGPIPE ends this script under pipefail.
    line="$("$exe" version | sed -n 1p)"
    [[ "$line" == Xray* ]] || fail "the new core doesn't run: $line"
    echo "  $line"
  fi
done

echo "Core ready in ${OUT_ROOT#"$APP_DIR"/}/ (${TARGETS[*]})."
