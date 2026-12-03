# SPDX-License-Identifier: GPL-2.0
#
# eBPF classifier for the GL-MT6000 chain: lets the traffic that terminates
# on the router itself leave the eth1 ingress chain before the mirred that
# sends everything else to ifb4eth1 (cake). Installed, never attached by this
# package: the filter is posed by rc.local, next to the mirred it precedes.

include $(TOPDIR)/rules.mk

PKG_NAME:=ifb-local-bypass
PKG_VERSION:=1.0.0
PKG_RELEASE:=1

PKG_LICENSE:=GPL-2.0
PKG_MAINTAINER:=khristophe972-glitch

PKG_BUILD_DEPENDS:=bpf-headers
PKG_BUILD_PARALLEL:=1

include $(INCLUDE_DIR)/package.mk
include $(INCLUDE_DIR)/bpf.mk

define Package/ifb-local-bypass
  SECTION:=net
  CATEGORY:=Network
  TITLE:=eBPF filter keeping locally-terminated traffic out of the ifb
  DEPENDS:=+kmod-sched-core +kmod-sched-bpf $(BPF_DEPENDS)
endef

define Package/ifb-local-bypass/description
 Classifier for the eth1 ingress chain. It looks the packet's 4-tuple up in
 the local socket table: a socket of the router means the packet is not to be
 forwarded, and TC_ACT_OK leaves the chain before the mirred to ifb4eth1, so
 the router's own flows skip the shaping detour. Anything else falls through
 to the next filter (TC_ACT_UNSPEC). Attaching it is rc.local's job.
endef

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
	$(CP) ./src/* $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(call CompileBPF,$(PKG_BUILD_DIR)/ifb-local-bypass.c)
endef

define Package/ifb-local-bypass/install
	$(INSTALL_DIR) $(1)/lib/bpf
	$(INSTALL_DATA) $(PKG_BUILD_DIR)/ifb-local-bypass.o $(1)/lib/bpf/
endef

$(eval $(call BuildPackage,ifb-local-bypass))
