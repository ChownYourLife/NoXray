# Sourced by build_core.sh and openwrt/build.sh: lays NoXray's own outbounds (core/) and the modules
# they need over the Xray checkout, through GOFLAGS. Takes $APP_DIR, $SRC, $OUT_ROOT, pin(), fail() and
# download_hint(); sets $TAILSCALE and $OWN_FILES.
# shellcheck shell=bash disable=SC2034

# Only Go sees them, while it builds: the checkout, which can be yours (XRAY_SRC), stays as it is.
TAILSCALE="tailscale.com@$(pin TAILSCALE_VERSION)"
OVERLAY="$OUT_ROOT/overlay"
mkdir -p "$OVERLAY"
cp "$SRC/go.mod" "$SRC/go.sum" "$OVERLAY/"
(cd "$SRC" && go get -modfile="$OVERLAY/go.mod" "$TAILSCALE" 2>/dev/null) || { download_hint; fail "Go couldn't download $TAILSCALE."; }
# Go picks its version by the checkout's go.mod, and Tailscale may need a newer one.
export GOTOOLCHAIN="${GOTOOLCHAIN:-go$(sed -n 's/^go \([0-9][0-9.]*\).*/\1/p' "$OVERLAY/go.mod" | head -1)+auto}"
OWN_FILES="$(cd "$APP_DIR/core" && find . -type f -name '*.go' ! -name '*_test.go' | sed 's|^\./||' | LC_ALL=C sort)"
{
  echo '{"Replace": {'
  while read -r file; do echo "\"$SRC/$file\": \"$APP_DIR/core/$file\","; done <<< "$OWN_FILES" | sed '$ s/,$//'
  echo '}}'
} > "$OVERLAY/overlay.json"
# ts_omit_logtail: leaves out Tailscale's log upload.
export GOFLAGS="$GOFLAGS -mod=mod '-modfile=$OVERLAY/go.mod' '-overlay=$OVERLAY/overlay.json' -tags=ts_omit_logtail"
