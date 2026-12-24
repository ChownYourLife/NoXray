#!/bin/sh
set -eu

SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
INSTALL_DEPS=0

for arg in "$@"; do
  case "$arg" in
    --install-deps) INSTALL_DEPS=1 ;;
    -h|--help)
      echo "Usage: sh install.sh [--install-deps]"
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [ "$(id -u)" -ne 0 ]; then
  echo "Please run as root." >&2
  exit 1
fi

if [ ! -f "$SCRIPT_DIR/noxray-openwrt" ]; then
  echo "Missing $SCRIPT_DIR/noxray-openwrt." >&2
  exit 1
fi
chmod 0755 "$SCRIPT_DIR/noxray-openwrt"
if ! "$SCRIPT_DIR/noxray-openwrt" -version >/dev/null 2>&1; then
  ARCH="$(uname -m)"
  case "$ARCH" in
    aarch64|arm64) WANT="arm64" ;;
    armv7*|armhf) WANT="armv7" ;;
    x86_64|amd64) WANT="amd64" ;;
    *) WANT="matching ($ARCH)" ;;
  esac
  echo "Error: this binary cannot run on $ARCH (expected noxray-openwrt-$WANT.tar.gz)." >&2
  exit 1
fi

check_deps() {
  missing=""
  command -v nft >/dev/null 2>&1 || missing="$missing nftables-json"
  if ! command -v ip >/dev/null 2>&1 || ip rule help 2>&1 | grep -qi "BusyBox"; then
    missing="$missing ip-full"
  fi
  if [ ! -d /lib/modules/"$(uname -r)" ] || ! ls /lib/modules/"$(uname -r)"/*nft*tproxy* >/dev/null 2>&1; then
    if ! lsmod 2>/dev/null | grep -q nft_tproxy; then
      missing="$missing kmod-nft-tproxy"
    fi
  fi
  if [ ! -d /sys/module/nft_socket ] && ! ls /lib/modules/"$(uname -r)"/*nft*socket* >/dev/null 2>&1; then
    missing="$missing kmod-nft-socket"
  fi
  [ -f /etc/ssl/certs/ca-certificates.crt ] || missing="$missing ca-bundle"
  echo "$missing"
}

MISSING="$(check_deps)"
if [ -n "$MISSING" ]; then
  if [ "$INSTALL_DEPS" -eq 1 ]; then
    echo "Installing dependencies:$MISSING"
    if command -v apk >/dev/null 2>&1; then
      apk update
      # shellcheck disable=SC2086
      apk add $MISSING
    elif command -v opkg >/dev/null 2>&1; then
      opkg update
      # shellcheck disable=SC2086
      opkg install $MISSING
    else
      echo "Neither opkg nor apk found. Install manually:$MISSING" >&2
      exit 1
    fi
  else
    echo "Missing OpenWrt packages:$MISSING" >&2
    if command -v apk >/dev/null 2>&1; then
      echo "Run: apk update && apk add$MISSING" >&2
    else
      echo "Run: opkg update && opkg install$MISSING" >&2
    fi
    echo "Or re-run with: sh $0 --install-deps" >&2
    exit 1
  fi
fi

mkdir -p /etc/noxray /usr/share/noxray /usr/bin
chmod 0700 /etc/noxray

if [ -x /etc/init.d/noxray ]; then
  /etc/init.d/noxray stop >/dev/null 2>&1 || true
  /etc/init.d/noxray disable >/dev/null 2>&1 || true
fi

cp "$SCRIPT_DIR/noxray-openwrt" /usr/bin/noxray-openwrt
chmod 0755 /usr/bin/noxray-openwrt

for dat in geoip.dat geosite.dat; do
  if [ -s "$SCRIPT_DIR/$dat" ]; then
    cp "$SCRIPT_DIR/$dat" "/usr/share/noxray/$dat"
    chmod 0644 "/usr/share/noxray/$dat"
  fi
done

cp "$SCRIPT_DIR/noxray.init" /etc/init.d/noxray
chmod 0755 /etc/init.d/noxray

if [ -f "$SCRIPT_DIR/noxray.fw4.include" ]; then
  cp "$SCRIPT_DIR/noxray.fw4.include" /usr/share/noxray/fw4-include.sh
  chmod 0755 /usr/share/noxray/fw4-include.sh
fi
if [ -f "$SCRIPT_DIR/noxray.uci-defaults" ]; then
  sh "$SCRIPT_DIR/noxray.uci-defaults" || true
fi

if [ -d /usr/share/luci/menu.d ] && [ -d "$SCRIPT_DIR/luci" ]; then
  mkdir -p /usr/share/luci/menu.d /usr/share/rpcd/acl.d /www/luci-static/resources/view/noxray
  cp "$SCRIPT_DIR/luci/menu.json" /usr/share/luci/menu.d/luci-app-noxray.json
  cp "$SCRIPT_DIR/luci/acl.json" /usr/share/rpcd/acl.d/luci-app-noxray.json
  cp "$SCRIPT_DIR/luci/view.js" /www/luci-static/resources/view/noxray/main.js
  rm -f /tmp/luci-indexcache* 2>/dev/null || true
  rm -rf /tmp/luci-modulecache 2>/dev/null || true
  if [ -x /etc/init.d/rpcd ]; then
    /etc/init.d/rpcd reload >/dev/null 2>&1 || /etc/init.d/rpcd restart >/dev/null 2>&1 || true
  fi
fi

/etc/init.d/noxray enable
/etc/init.d/noxray start
sleep 1
if ! pidof noxray-openwrt >/dev/null 2>&1; then
  echo "Error: noxray-openwrt failed to stay running. Recent logs:" >&2
  logread | grep -i noxray | tail -n 10 >&2 || true
  exit 1
fi

LAN_IP="$(uci -q get network.lan.ipaddr 2>/dev/null | cut -d/ -f1 || true)"
[ -n "$LAN_IP" ] || LAN_IP="192.168.1.1"
echo "NoXray installed and running."
echo "Web UI: http://$LAN_IP:9090"
