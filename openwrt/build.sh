#!/usr/bin/env bash
set -euo pipefail

OPENWRT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$OPENWRT_DIR/.." && pwd)"
APP_DIR="$REPO_DIR/app"
APP_VERSION="${NOXRAY_VERSION:-}"
if [[ -z "$APP_VERSION" && -r "$REPO_DIR/app/pubspec.yaml" ]]; then
  APP_VERSION="$(sed -n 's/^version:[[:space:]]*\([^+#[:space:]]*\).*/\1/p' "$REPO_DIR/app/pubspec.yaml" | head -n 1)"
fi
if [[ -z "$APP_VERSION" && -r "$REPO_DIR/VERSION" ]]; then
  APP_VERSION="$(tr -d '[:space:]' < "$REPO_DIR/VERSION")"
fi
APP_VERSION="${APP_VERSION:-1.1.3}"
OUT_ROOT="$OPENWRT_DIR/build"
RUN_TESTS=0
BUILD_PKG=1
TARGETS=()

fail() { echo "openwrt/build.sh: $*" >&2; exit 1; }

for arg in "$@"; do
  case "$arg" in
    --test) RUN_TESTS=1 ;;
    --no-pkg) BUILD_PKG=0 ;;
    --pkg) BUILD_PKG=1 ;;
    arm64|armv7|amd64|host) TARGETS+=("$arg") ;;
    all) TARGETS+=(arm64 armv7 amd64) ;;
    -h|--help)
      echo "Usage: bash openwrt/build.sh [--test] [--no-pkg] [arm64|armv7|amd64|host|all ...]"
      exit 0
      ;;
    *) fail "unknown argument '$arg'" ;;
  esac
done

if [[ $RUN_TESTS == 0 && ${#TARGETS[@]} -eq 0 ]]; then
  TARGETS=(arm64 armv7 amd64)
fi

command -v git >/dev/null 2>&1 || fail "git is required"
command -v go >/dev/null 2>&1 || fail "go is required"

pin() { sed -n "s/^$1=//p" "$APP_DIR/tool/xray_core.env" | tail -1 | tr -d '\r[:space:]'; }
REPO="${XRAY_REPO:-$(pin XRAY_REPO)}"
COMMIT="${XRAY_COMMIT:-$(pin XRAY_COMMIT)}"

if [[ -n "${XRAY_SRC:-}" ]]; then
  SRC="$(cd "$XRAY_SRC" && pwd)"
  BUILD="$(git -C "$SRC" rev-parse --short HEAD 2>/dev/null || echo dev)"
else
  [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "invalid XRAY_COMMIT in app/tool/xray_core.env"
  SRC="$APP_DIR/build/xray-src"
  BUILD="${COMMIT:0:7}"
  if [[ ! -d "$SRC/.git" ]]; then
    mkdir -p "$SRC"
    git init -q "$SRC"
    git -C "$SRC" remote add origin "$REPO"
  fi
  git -C "$SRC" remote set-url origin "$REPO"
  if ! git -C "$SRC" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
    echo "› Fetching Xray core $BUILD…"
    git -C "$SRC" fetch -q --depth 1 origin "$COMMIT"
  fi
  git -C "$SRC" -c advice.detachedHead=false checkout -q --force "$COMMIT"
  git -C "$SRC" clean -qfdx
fi

GEO_DIR="$APP_DIR/build/core/geo"
if [[ ${#TARGETS[@]} -gt 0 ]] && [[ ! -s "$GEO_DIR/geoip.dat" || ! -s "$GEO_DIR/geosite.dat" ]]; then
  echo "› Fetching geo files via app/tool/build_core.sh…"
  mkdir -p "$GEO_DIR"
  GEO_BASE="https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download"
  for f in geoip.dat geosite.dat; do
    if [[ ! -s "$GEO_DIR/$f" ]]; then
      curl -fsSL --retry 3 -o "$GEO_DIR/$f" "$GEO_BASE/$f" || echo "warning: could not fetch $f" >&2
    fi
  done
fi

PKG_DIR="$SRC/noxray_openwrt"
cleanup() {
  rm -rf "$PKG_DIR"
}
trap cleanup EXIT

rm -rf "$PKG_DIR"
cp -R "$OPENWRT_DIR/src" "$PKG_DIR"

export CGO_ENABLED=0 GOWORK=off GOFLAGS="${GOFLAGS:-}"
download_hint() { echo "If a download failed, set GOPROXY or connect through a proxy first." >&2; }
source "$APP_DIR/tool/overlay.sh"
MODULE="$(cd "$SRC" && go list -m)"
GO_VERSION="$(cd "$SRC" && go env GOVERSION)"

if [[ $RUN_TESTS == 1 ]]; then
  echo "› Running OpenWrt vet & tests against Xray-core ($BUILD)…"
  test_geo=""
  if [[ -s "$GEO_DIR/geoip.dat" && -s "$GEO_DIR/geosite.dat" ]]; then
    test_geo="$GEO_DIR"
  fi
  # go vet changes into every package's folder, and this one is only in the overlay. git clean removes it.
  mkdir -p "$SRC/proxy/tailscale"
  (
    cd "$SRC"
    go vet ./noxray_openwrt/...
    if [[ "${NOXRAY_NO_RACE:-0}" == "1" ]]; then
      NOXRAY_TEST_GEO="$test_geo" go test -v ./noxray_openwrt/...
    else
      CGO_ENABLED=1 NOXRAY_TEST_GEO="$test_geo" go test -race -v ./noxray_openwrt/...
    fi
  )
fi

build_one() {
  local target="$1" goos="$2" goarch="$3" goarm="${4:-}"
  local dir="$OUT_ROOT/$target"
  rm -rf "$dir"
  mkdir -p "$dir/luci"

  echo "› Building $target ($goos/$goarch${goarm:+ GOARM=$goarm})…"
  (
    cd "$SRC"
    GOOS="$goos" GOARCH="$goarch" GOARM="$goarm" \
      go build -trimpath -buildvcs=false \
      -ldflags="-s -w -buildid= -X $MODULE/core.build=$BUILD -X main.AppVersion=$APP_VERSION" \
      -o "$dir/noxray-openwrt" ./noxray_openwrt
  )
  chmod 0755 "$dir/noxray-openwrt"

  cp "$OPENWRT_DIR/files/noxray.init" "$dir/noxray.init"
  cp "$OPENWRT_DIR/files/install.sh" "$dir/install.sh"
  cp "$OPENWRT_DIR/files/noxray.fw4.include" "$dir/noxray.fw4.include"
  cp "$OPENWRT_DIR/files/noxray.uci-defaults" "$dir/noxray.uci-defaults"
  chmod 0755 "$dir/noxray.init" "$dir/install.sh" "$dir/noxray.fw4.include" "$dir/noxray.uci-defaults"
  cp "$OPENWRT_DIR/files/luci/"* "$dir/luci/"
  cp "$SRC/LICENSE" "$dir/LICENSE"
  cat > "$dir/SOURCE.txt" <<EOF
NoXray OpenWrt client (embedded NoDelay Xray core)
NoXray version: $APP_VERSION
Core repo: ${REPO%.git} @ $COMMIT
Built with $GO_VERSION (CGO_ENABLED=0 GOOS=$goos GOARCH=$goarch${goarm:+ GOARM=$goarm})
It also contains NoXray's Tailscale outbound (app/core) and $TAILSCALE, under this license:

EOF
  cat "$(cd "$SRC" && go list -m -f '{{.Dir}}' tailscale.com)/LICENSE" >> "$dir/SOURCE.txt"

  for f in geoip.dat geosite.dat; do
    if [[ -s "$GEO_DIR/$f" ]]; then
      cp "$GEO_DIR/$f" "$dir/$f"
    fi
  done

  if [[ "$target" != "host" ]]; then
    local archive="$OUT_ROOT/noxray-openwrt-$target.tar.gz"
    tar -C "$OUT_ROOT" -czf "$archive" "$target"
    echo "  Archive: ${archive#"$REPO_DIR"/} ($(du -h "$archive" | cut -f1))"
    if [[ $BUILD_PKG == 1 && -x "$OPENWRT_DIR/package.sh" ]]; then
      NOXRAY_VERSION="$APP_VERSION" OUT_DIR="$OUT_ROOT" bash "$OPENWRT_DIR/package.sh" "$target" "$dir"
    fi
  fi
}

for t in "${TARGETS[@]}"; do
  case "$t" in
    arm64) build_one arm64 linux arm64 ;;
    armv7) build_one armv7 linux arm 7 ;;
    amd64) build_one amd64 linux amd64 ;;
    host)
      host_os="$(go env GOOS)"
      host_arch="$(go env GOARCH)"
      build_one host "$host_os" "$host_arch"
      ;;
  esac
done

echo "Done."
