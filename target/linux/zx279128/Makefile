# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk

BOARD:=zx279128
BOARDNAME:=ZTE ZX279128
SUBTARGETS:=generic
FEATURES:=dt gpio ramdisk cpiogz squashfs nand pci pcie
KERNEL_PATCHVER:=7.3

DEVICE_TYPE:=basic

SCAN_DEPS = image/boards/*.mk

define Target/Description
	Build images for the ZTE / Sanechips ZX279128 SoC family
	(ARMv7 dual Cortex-A9 gateways with on-SoC PPE engine and GE PHYs).
endef

include $(INCLUDE_DIR)/target.mk

ifneq ($(DUMP),1)
  ifneq ($(call qstrip,$(CONFIG_EXTERNAL_KERNEL_TREE))$(call qstrip,$(CONFIG_KERNEL_GIT_CLONE_URI)),)
    $(error The zx279128 target uses its Linux 7.3 patch series. Clear CONFIG_EXTERNAL_KERNEL_TREE and CONFIG_KERNEL_GIT_CLONE_URI)
  endif
endif

$(eval $(call BuildTarget))
