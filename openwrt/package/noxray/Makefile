include $(TOPDIR)/rules.mk

PKG_NAME:=noxray
APP_VERSION:=$(shell sed -n 's/^version:[[:space:]]*\([^+\#[:space:]]*\).*/\1/p' ../../../app/pubspec.yaml 2>/dev/null | head -n 1)
PKG_VERSION:=$(or $(NOXRAY_VERSION),$(APP_VERSION),$(shell cat ../../../VERSION 2>/dev/null),1.1.3)
PKG_RELEASE:=1

PKG_LICENSE:=MPL-2.0
PKG_MAINTAINER:=NoDelay <https://github.com/chownyourlife/NoXray>

include $(INCLUDE_DIR)/package.mk

define Package/noxray
  SECTION:=net
  CATEGORY:=Network
  TITLE:=NoXray transparent proxy client for OpenWrt
  URL:=https://github.com/chownyourlife/NoXray
  DEPENDS:=+kmod-nft-tproxy +kmod-nft-socket +ip-full +ca-bundle +nftables-json
endef

define Package/noxray/description
  Single-binary OpenWrt router proxy client embedding NoDelay's Xray core,
  a built-in Web UI on port 9090, LuCI menu integration, and nftables TPROXY
  interception with fw4 integration.
endef

define Package/noxray/conffiles
/etc/noxray/
/etc/noxray/state.json
endef

# Prebuilt binary directory (produced by openwrt/build.sh) or OpenWrt SDK build.
NOXRAY_STAGE_DIR?=$(CURDIR)/../../build/$(if $(filter aarch64%,$(ARCH)),arm64,$(if $(filter arm%,$(ARCH)),armv7,amd64))

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Compile
	@if [ ! -x "$(NOXRAY_STAGE_DIR)/noxray-openwrt" ]; then \
		echo "Run 'bash openwrt/build.sh $(if $(filter aarch64%,$(ARCH)),arm64,$(if $(filter arm%,$(ARCH)),armv7,amd64))' first (or set NOXRAY_STAGE_DIR)." >&2; \
		exit 1; \
	fi
endef

define Package/noxray/install
	$(INSTALL_DIR) $(1)/usr/bin
	$(INSTALL_BIN) $(NOXRAY_STAGE_DIR)/noxray-openwrt $(1)/usr/bin/noxray-openwrt

	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) $(CURDIR)/../../files/noxray.init $(1)/etc/init.d/noxray

	$(INSTALL_DIR) $(1)/etc/noxray
	chmod 0700 $(1)/etc/noxray

	$(INSTALL_DIR) $(1)/usr/share/noxray
	$(INSTALL_BIN) $(CURDIR)/../../files/noxray.fw4.include $(1)/usr/share/noxray/fw4-include.sh
	$(if $(wildcard $(NOXRAY_STAGE_DIR)/geoip.dat),$(INSTALL_DATA) $(NOXRAY_STAGE_DIR)/geoip.dat $(1)/usr/share/noxray/geoip.dat)
	$(if $(wildcard $(NOXRAY_STAGE_DIR)/geosite.dat),$(INSTALL_DATA) $(NOXRAY_STAGE_DIR)/geosite.dat $(1)/usr/share/noxray/geosite.dat)

	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) $(CURDIR)/../../files/noxray.uci-defaults $(1)/etc/uci-defaults/99-noxray

	$(INSTALL_DIR) $(1)/etc/sysupgrade.conf.d
	printf '/etc/noxray/\n' > $(1)/etc/sysupgrade.conf.d/noxray.conf

	$(INSTALL_DIR) $(1)/usr/share/luci/menu.d $(1)/usr/share/rpcd/acl.d $(1)/www/luci-static/resources/view/noxray
	$(INSTALL_DATA) $(CURDIR)/../../files/luci/menu.json $(1)/usr/share/luci/menu.d/luci-app-noxray.json
	$(INSTALL_DATA) $(CURDIR)/../../files/luci/acl.json $(1)/usr/share/rpcd/acl.d/luci-app-noxray.json
	$(INSTALL_DATA) $(CURDIR)/../../files/luci/view.js $(1)/www/luci-static/resources/view/noxray/main.js
endef

define Package/noxray/postinst
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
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
endef

define Package/noxray/prerm
#!/bin/sh
[ -n "$${IPKG_INSTROOT}" ] && exit 0
/etc/init.d/noxray stop >/dev/null 2>&1 || true
/etc/init.d/noxray disable >/dev/null 2>&1 || true
if command -v uci >/dev/null 2>&1 && [ -f /etc/config/firewall ]; then
	if [ "$$(uci -q get firewall.noxray || true)" = "include" ]; then
		uci delete firewall.noxray >/dev/null 2>&1 || true
		uci commit firewall >/dev/null 2>&1 || true
	fi
fi
exit 0
endef

$(eval $(call BuildPackage,noxray))
