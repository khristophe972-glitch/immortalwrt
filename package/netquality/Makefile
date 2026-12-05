# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=netquality
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=khristophe972-glitch

include $(INCLUDE_DIR)/package.mk

define Package/netquality
  SECTION:=net
  CATEGORY:=Network
  DEPENDS:=+ucode +ucode-mod-fs +ucode-mod-uci +bind-dig +rpcd-mod-ucode
  TITLE:=Continuous latency and DNS quality probe (gateway, internet, DNS)
  PKGARCH:=all
endef

define Package/netquality/description
  Probes every few seconds the latency of the WAN gateway, of an internet
  target and of DNS lookups through the router's resolver, keeps an hour of
  samples and a minute history, and serves them over ubus (netquality
  status/history) for the LuCI Network quality page.
endef

define Package/netquality/conffiles
/etc/config/netquality
endef

define Package/netquality/postinst
#!/bin/sh
[ -x /etc/init.d/netquality ] && /etc/init.d/netquality enable
# a runtime install: rpcd must load the new plugin object
[ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd reload
exit 0
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/netquality/install
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/netquality $(1)/etc/config/netquality
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/netquality $(1)/etc/init.d/netquality
	$(INSTALL_DIR) $(1)/usr/lib/netquality
	$(INSTALL_BIN) ./files/usr/lib/netquality/netquality.uc $(1)/usr/lib/netquality/netquality.uc
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/90-netquality $(1)/etc/uci-defaults/90-netquality
	$(INSTALL_DIR) $(1)/usr/share/rpcd/ucode
	$(INSTALL_DATA) ./files/usr/share/rpcd/ucode/netquality.uc $(1)/usr/share/rpcd/ucode/netquality.uc
	$(INSTALL_DIR) $(1)/usr/share/rpcd/acl.d
	$(INSTALL_DATA) ./files/usr/share/rpcd/acl.d/netquality.json $(1)/usr/share/rpcd/acl.d/netquality.json
endef

$(eval $(call BuildPackage,netquality))
