#!/usr/bin/env bash
# Build an OpenWrt .ipk (opkg) and optionally .apk (OpenWrt 25.12+ apk-tools)
# package from a staged openwrt/build/<arch> directory produced by openwrt/build.sh.
set -euo pipefail

OPENWRT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(cd "$OPENWRT_DIR/.." && pwd)"
VERSION="${NOXRAY_VERSION:-}"
if [[ -z "$VERSION" && -r "$REPO_DIR/app/pubspec.yaml" ]]; then
  VERSION="$(sed -n 's/^version:[[:space:]]*\([^+#[:space:]]*\).*/\1/p' "$REPO_DIR/app/pubspec.yaml" | head -n 1)"
fi
if [[ -z "$VERSION" && -r "$REPO_DIR/VERSION" ]]; then
  VERSION="$(tr -d '[:space:]' < "$REPO_DIR/VERSION")"
fi
VERSION="${VERSION:-1.1.3}"
RELEASE="${NOXRAY_RELEASE:-1}"
OUT_DIR="${OUT_DIR:-$OPENWRT_DIR/build}"

usage() {
  cat <<'EOF'
Usage: bash openwrt/package.sh <arm64|armv7|amd64> [stage_dir]

Builds an OpenWrt .ipk package (and an .apk package when apk-tools mkpkg is
available on PATH) with fw4 include integration and /etc/noxray conffile
preservation.
EOF
}

if [[ $# -lt 1 || "$1" == "-h" || "$1" == "--help" ]]; then
  usage
  exit 0
fi

TARGET="$1"
STAGE_DIR="${2:-$OUT_DIR/$TARGET}"
case "$TARGET" in
  arm64) PKG_ARCH="aarch64_generic" ;;
  armv7) PKG_ARCH="arm_cortex-a7_neon-vfpv4" ;;
  amd64) PKG_ARCH="x86_64" ;;
  *) echo "openwrt/package.sh: unsupported target '$TARGET' (expected arm64, armv7, or amd64)" >&2; exit 1 ;;
esac

if [[ ! -x "$STAGE_DIR/noxray-openwrt" ]]; then
  echo "openwrt/package.sh: missing $STAGE_DIR/noxray-openwrt (run bash openwrt/build.sh $TARGET first)" >&2
  exit 1
fi

WORK="$(mktemp -d)"
cleanup() { rm -rf "$WORK"; }
trap cleanup EXIT

ROOT="$WORK/data"
CTRL="$WORK/control"
mkdir -p \
  "$ROOT/usr/bin" \
  "$ROOT/etc/init.d" \
  "$ROOT/etc/noxray" \
  "$ROOT/etc/uci-defaults" \
  "$ROOT/etc/sysupgrade.conf.d" \
  "$ROOT/usr/share/noxray" \
  "$ROOT/usr/share/luci/menu.d" \
  "$ROOT/usr/share/rpcd/acl.d" \
  "$ROOT/www/luci-static/resources/view/noxray" \
  "$CTRL"

install -m 0755 "$STAGE_DIR/noxray-openwrt" "$ROOT/usr/bin/noxray-openwrt"
install -m 0755 "$OPENWRT_DIR/files/noxray.init" "$ROOT/etc/init.d/noxray"
install -m 0755 "$OPENWRT_DIR/files/noxray.fw4.include" "$ROOT/usr/share/noxray/fw4-include.sh"
install -m 0755 "$OPENWRT_DIR/files/noxray.uci-defaults" "$ROOT/etc/uci-defaults/99-noxray"
chmod 0700 "$ROOT/etc/noxray"
printf '/etc/noxray/\n' > "$ROOT/etc/sysupgrade.conf.d/noxray.conf"
chmod 0644 "$ROOT/etc/sysupgrade.conf.d/noxray.conf"

for dat in geoip.dat geosite.dat; do
  if [[ -s "$STAGE_DIR/$dat" ]]; then
    install -m 0644 "$STAGE_DIR/$dat" "$ROOT/usr/share/noxray/$dat"
  fi
done

install -m 0644 "$OPENWRT_DIR/files/luci/menu.json" "$ROOT/usr/share/luci/menu.d/luci-app-noxray.json"
install -m 0644 "$OPENWRT_DIR/files/luci/acl.json" "$ROOT/usr/share/rpcd/acl.d/luci-app-noxray.json"
install -m 0644 "$OPENWRT_DIR/files/luci/view.js" "$ROOT/www/luci-static/resources/view/noxray/main.js"

INSTALLED_SIZE="$(du -sk "$ROOT" | awk '{print $1}')"

cat > "$CTRL/control" <<EOF
Package: noxray
Version: ${VERSION}-${RELEASE}
Depends: libc, kmod-nft-tproxy, kmod-nft-socket, ip-full, ca-bundle, nftables-json
Section: net
Architecture: ${PKG_ARCH}
Installed-Size: ${INSTALLED_SIZE}
License: MPL-2.0
Maintainer: NoDelay <https://github.com/chownyourlife/NoXray>
Description: NoXray transparent proxy client for OpenWrt (Xray core, Web UI, fw4 TPROXY)
EOF

cat > "$CTRL/conffiles" <<'EOF'
/etc/noxray/state.json
/etc/sysupgrade.conf.d/noxray.conf
EOF

cat > "$CTRL/postinst" <<'EOF'
#!/bin/sh
[ -n "${IPKG_INSTROOT:-}" ] && exit 0
chmod 0700 /etc/noxray 2>/dev/null || true
if [ -x /etc/uci-defaults/99-noxray ]; then
  /etc/uci-defaults/99-noxray && rm -f /etc/uci-defaults/99-noxray
fi
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd reload >/dev/null 2>&1 || true
/etc/init.d/noxray enable >/dev/null 2>&1 || true
/etc/init.d/noxray restart >/dev/null 2>&1 || true
exit 0
EOF

cat > "$CTRL/prerm" <<'EOF'
#!/bin/sh
[ -n "${IPKG_INSTROOT:-}" ] && exit 0
/etc/init.d/noxray stop >/dev/null 2>&1 || true
/etc/init.d/noxray disable >/dev/null 2>&1 || true
if command -v uci >/dev/null 2>&1 && [ -f /etc/config/firewall ]; then
  if [ "$(uci -q get firewall.noxray || true)" = "include" ]; then
    uci delete firewall.noxray >/dev/null 2>&1 || true
    uci commit firewall >/dev/null 2>&1 || true
  fi
fi
exit 0
EOF

chmod 0755 "$CTRL/postinst" "$CTRL/prerm"

# Build deterministic tarballs compatible with OpenWrt opkg (BSD tar on macOS & GNU tar on Linux).
tar_create() {
  local dir="$1" out="$2"
  if tar --version 2>/dev/null | grep -qi "gnu"; then
    (cd "$dir" && tar --numeric-owner --owner=0 --group=0 -czf "$out" ./*)
  else
    (cd "$dir" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 -czf "$out" ./*)
  fi
}

printf '2.0\n' > "$WORK/debian-binary"
tar_create "$CTRL" "$WORK/control.tar.gz"
tar_create "$ROOT" "$WORK/data.tar.gz"

mkdir -p "$OUT_DIR"
IPK_PATH="$OUT_DIR/noxray-${VERSION}-${TARGET}.ipk"
if tar --version 2>/dev/null | grep -qi "gnu"; then
  (cd "$WORK" && tar --numeric-owner --owner=0 --group=0 -czf "$IPK_PATH" ./debian-binary ./data.tar.gz ./control.tar.gz)
else
  (cd "$WORK" && COPYFILE_DISABLE=1 tar --uid 0 --gid 0 -czf "$IPK_PATH" ./debian-binary ./data.tar.gz ./control.tar.gz)
fi
echo "  IPK: ${IPK_PATH#"$REPO_DIR"/} ($(du -h "$IPK_PATH" | cut -f1))"

# Build OpenWrt 25.12+ APK v3 package if apk mkpkg (apk-tools >= 3) is installed.
if command -v apk >/dev/null 2>&1 && apk mkpkg --help >/dev/null 2>&1; then
  APK_PATH="$OUT_DIR/noxray-${VERSION}-${TARGET}.apk"
  apk mkpkg \
    --info "name:noxray" \
    --info "version:${VERSION}-r${RELEASE}" \
    --info "arch:${PKG_ARCH}" \
    --info "license:MPL-2.0" \
    --info "description:NoXray transparent proxy client for OpenWrt" \
    --info "url:https://github.com/chownyourlife/NoXray" \
    --info "depends:kmod-nft-tproxy kmod-nft-socket ip-full ca-bundle nftables-json" \
    --script "post-install:$CTRL/postinst" \
    --script "pre-deinstall:$CTRL/prerm" \
    --files "$ROOT" \
    --output "$APK_PATH"
  echo "  APK: ${APK_PATH#"$REPO_DIR"/} ($(du -h "$APK_PATH" | cut -f1))"
fi
