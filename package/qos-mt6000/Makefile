# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

PKG_NAME:=qos-mt6000
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0-only
PKG_MAINTAINER:=khristophe972-glitch

include $(INCLUDE_DIR)/package.mk

define Package/qos-mt6000
  SECTION:=net
  CATEGORY:=Network
  DEPENDS:=+tc +kmod-sched-cake +kmod-ifb +nftables
  TITLE:=Root cake_mq qdisc manager for the GL-MT6000 WAN port
  PKGARCH:=all
endef

define Package/qos-mt6000/description
  Applies the root cake_mq qdisc of the WAN port from /etc/config/qos-mt6000
  (validated values, tc qdisc replace, cake_mq debugfs tuning) and reapplies
  it when the WAN interface comes up. Also installs the qosmark service that
  marks forwarded flows with a DSCP from /etc/config/qosmark.
endef

define Package/qos-mt6000/conffiles
/etc/config/qos-mt6000
/etc/config/qosmark
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
endef

define Package/qos-mt6000/install
	$(INSTALL_DIR) $(1)/etc/config
	$(INSTALL_CONF) ./files/etc/config/qos-mt6000 $(1)/etc/config/qos-mt6000
	$(INSTALL_CONF) ./files/etc/config/qosmark $(1)/etc/config/qosmark
	$(INSTALL_DIR) $(1)/etc/init.d
	$(INSTALL_BIN) ./files/etc/init.d/qos-mt6000 $(1)/etc/init.d/qos-mt6000
	$(INSTALL_BIN) ./files/etc/init.d/qos-mt6000-poc $(1)/etc/init.d/qos-mt6000-poc
	$(INSTALL_BIN) ./files/etc/init.d/qos-mt6000-system $(1)/etc/init.d/qos-mt6000-system
	$(INSTALL_BIN) ./files/etc/init.d/qosmark $(1)/etc/init.d/qosmark
	$(INSTALL_DIR) $(1)/etc/uci-defaults
	$(INSTALL_BIN) ./files/etc/uci-defaults/99-enable-qosmark $(1)/etc/uci-defaults/99-enable-qosmark
	$(INSTALL_DIR) $(1)/etc/hotplug.d/ieee80211
	$(INSTALL_BIN) ./files/etc/hotplug.d/ieee80211/40-qos-mt6000-wifi $(1)/etc/hotplug.d/ieee80211/40-qos-mt6000-wifi
	$(INSTALL_DIR) $(1)/etc/hotplug.d/iface
	$(INSTALL_BIN) ./files/etc/hotplug.d/iface/99-mtk-rss-hash $(1)/etc/hotplug.d/iface/99-mtk-rss-hash
	$(INSTALL_DIR) $(1)/usr/lib/qos-mt6000
	$(INSTALL_BIN) ./files/usr/lib/qos-mt6000/qos-mt6000.sh $(1)/usr/lib/qos-mt6000/qos-mt6000.sh
	$(INSTALL_BIN) ./files/usr/lib/qos-mt6000/mt6000_QOS-script.sh $(1)/usr/lib/qos-mt6000/mt6000_QOS-script.sh
	$(INSTALL_DIR) $(1)/usr/lib/qos-mt6000/lib
	$(INSTALL_DATA) ./files/usr/lib/qos-mt6000/lib/*.sh $(1)/usr/lib/qos-mt6000/lib/
	$(INSTALL_DIR) $(1)/usr/lib/qos-mt6000/steps
	$(INSTALL_DATA) ./files/usr/lib/qos-mt6000/steps/*.sh $(1)/usr/lib/qos-mt6000/steps/
	$(INSTALL_DIR) $(1)/usr/lib/qos-mt6000/queue-setup
	$(INSTALL_DATA) ./files/usr/lib/qos-mt6000/queue-setup/*.qos $(1)/usr/lib/qos-mt6000/queue-setup/
	$(INSTALL_DIR) $(1)/usr/lib/qosmark
	$(INSTALL_BIN) ./files/usr/lib/qosmark/qosmark.sh $(1)/usr/lib/qosmark/qosmark.sh
endef

$(eval $(call BuildPackage,qos-mt6000))
