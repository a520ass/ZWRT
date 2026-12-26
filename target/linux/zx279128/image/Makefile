# SPDX-License-Identifier: GPL-2.0-only

include $(TOPDIR)/rules.mk
include $(INCLUDE_DIR)/image.mk

# Linux 7.3's dtc no longer implements this legacy graph check.
DTC_FLAGS := $(filter-out -Wno-graph_child_address,$(DTC_FLAGS))

define Build/zx279128-sysupgrade
	$(STAGING_DIR_HOST)/bin/python3 \
		$(CURDIR)/../mkfw/zx279128-mkfw.py \
		"$(IMAGE_KERNEL)" "$(IMAGE_ROOTFS)" "$@"
endef

# TFTP/ramboot 专用 load 地址。zImage 不能落在自己的解压目标 0x40008000 上：
# 老 uImage-ramboot-zx128 用的是 0x42800040（真机验证过），AUTO_ZRELADDR 下
# zreladdr = (pc & 0xF8000000) + 0x8000 仍然是 0x40008000，内核最终位置不变。
FIT_RAMBOOT_ADDR := 0x42800040

define Build/fit-ramboot
	$(TOPDIR)/scripts/mkits.sh -D $(DEVICE_NAME) -o $@.its -k $@ \
		-C $(word 1,$(1)) \
		$(if $(word 2,$(1)),-d $(word 2,$(1))) \
		-a $(FIT_RAMBOOT_ADDR) -e $(FIT_RAMBOOT_ADDR) -c config-1 \
		-A $(LINUX_KARCH) -v $(LINUX_VERSION)
	$(call Build/fit-image,$(1))
endef

define Device/Default
  PROFILES := Default
  FILESYSTEMS := squashfs
  DEVICE_DTS_DIR := $(DTS_DIR)/zte
  IMAGES :=
endef

-include $(sort $(wildcard $(CURDIR)/boards/*.mk))

$(eval $(call BuildImage))
