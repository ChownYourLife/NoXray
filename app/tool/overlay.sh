# Sourced by build_core.sh and openwrt/build.sh: lays NoXray's own outbounds (core/) and the modules
# they need over the Xray checkout, through GOFLAGS. Takes $APP_DIR, $SRC, $OUT_ROOT, pin(), fail() and
# download_hint(); sets $TAILSCALE and $OWN_FILES.
# Set NOXRAY_OVERLAY_TESTS=1 before sourcing to include *_test.go files in the overlay and populate
# transitive go.sum entries for running `go test -race` against app/core packages.
# Can also be executed directly with `--test [go test flags...]` to fetch/use the pinned Xray-core
# checkout, apply the test overlay, run `go vet`, and run `go test -race ./proxy/tailscale`.
# shellcheck shell=bash disable=SC2034

_noxray_apply_overlay() {
  # Only Go sees them, while it builds: the checkout, which can be yours (XRAY_SRC), stays as it is.
  TAILSCALE="tailscale.com@$(pin TAILSCALE_VERSION)"
  OVERLAY="$OUT_ROOT/overlay"
  mkdir -p "$OVERLAY"
  cp "$SRC/go.mod" "$SRC/go.sum" "$OVERLAY/"
  (cd "$SRC" && go get -modfile="$OVERLAY/go.mod" "$TAILSCALE" 2>/dev/null) || { download_hint; fail "Go couldn't download $TAILSCALE."; }
  # Go picks its version by the checkout's go.mod, and Tailscale may need a newer one.
  export GOTOOLCHAIN="${GOTOOLCHAIN:-go$(sed -n 's/^go \([0-9][0-9.]*\).*/\1/p' "$OVERLAY/go.mod" | head -1)+auto}"
  if [[ "${NOXRAY_OVERLAY_TESTS:-0}" == "1" ]]; then
    OWN_FILES="$(cd "$APP_DIR/core" && find . -type f -name '*.go' | sed 's|^\./||' | LC_ALL=C sort)"
  else
    OWN_FILES="$(cd "$APP_DIR/core" && find . -type f -name '*.go' ! -name '*_test.go' | sed 's|^\./||' | LC_ALL=C sort)"
  fi
  {
    echo '{"Replace": {'
    while read -r file; do echo "\"$SRC/$file\": \"$APP_DIR/core/$file\","; done <<< "$OWN_FILES" | sed '$ s/,$//'
    echo '}}'
  } > "$OVERLAY/overlay.json"
  # ts_omit_logtail: leaves out Tailscale's log upload.
  export GOFLAGS="$GOFLAGS -mod=mod '-modfile=$OVERLAY/go.mod' '-overlay=$OVERLAY/overlay.json' -tags=ts_omit_logtail"
  if [[ "${NOXRAY_OVERLAY_TESTS:-0}" == "1" ]]; then
    # Resolve transitive test dependencies into the temporary overlay go.sum so `go test` / `-race`
    # and `go vet` succeed cleanly even on a fresh checkout.
    (cd "$SRC" && go list -test ./proxy/tailscale >/dev/null) || { download_hint; fail "Go couldn't resolve Tailscale test dependencies."; }
  fi
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  set -euo pipefail
  if [[ "${1:-}" != "--test" ]]; then
    echo "Usage: bash app/tool/overlay.sh --test [extra go test args...]" >&2
    exit 2
  fi
  shift

  APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
  fail() { echo "overlay.sh: $*" >&2; exit 1; }
  pin() { sed -n "s/^$1=//p" "$APP_DIR/tool/xray_core.env" | tail -1 | tr -d '\r[:space:]'; }
  download_hint() { echo "If a download failed, set GOPROXY or connect through a proxy first." >&2; }

  REPO="${XRAY_REPO:-$(pin XRAY_REPO)}"
  COMMIT="${XRAY_COMMIT:-$(pin XRAY_COMMIT)}"
  if [[ -n "${XRAY_SRC:-}" ]]; then
    SRC="$(cd "$XRAY_SRC" && pwd)"
  else
    [[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] || fail "invalid XRAY_COMMIT in app/tool/xray_core.env"
    SRC="$APP_DIR/build/xray-src"
    if [[ ! -d "$SRC/.git" ]]; then
      mkdir -p "$SRC"
      git init -q "$SRC"
      git -C "$SRC" remote add origin "$REPO"
    fi
    git -C "$SRC" remote set-url origin "$REPO"
    if ! git -C "$SRC" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
      echo "› Fetching Xray core ${COMMIT:0:7}…"
      git -C "$SRC" fetch -q --depth 1 origin "$COMMIT" || fail "couldn't fetch $COMMIT from $REPO."
    fi
    git -C "$SRC" -c advice.detachedHead=false checkout -q --force "$COMMIT"
    git -C "$SRC" clean -qfdx
  fi

  OUT_ROOT="$(mktemp -d)"
  trap 'rm -rf "$OUT_ROOT"' EXIT
  export GOWORK=off GOFLAGS="${GOFLAGS:-}" NOXRAY_OVERLAY_TESTS=1
  _noxray_apply_overlay
  # go vet requires the target package directory to exist inside $SRC when overlaid; clean it up on exit
  # only if we created it.
  CREATED_TS_DIR=0
  if [[ ! -d "$SRC/proxy/tailscale" ]]; then
    mkdir -p "$SRC/proxy/tailscale"
    CREATED_TS_DIR=1
  fi
  cleanup_test_overlay() {
    if [[ $CREATED_TS_DIR == 1 ]]; then
      rmdir "$SRC/proxy/tailscale" 2>/dev/null || true
    fi
    rm -rf "$OUT_ROOT"
  }
  trap cleanup_test_overlay EXIT

  (cd "$SRC" && go vet ./proxy/tailscale ./infra/conf ./main/distro/all)
  (cd "$SRC" && CGO_ENABLED=1 go test -race -v "$@" ./proxy/tailscale)
else
  _noxray_apply_overlay
fi
