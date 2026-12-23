# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN GM630（ZX279128S，512 MiB DDR3，256 MiB 并行 NAND）
#  - 4x 内置 GbE PHY（wan/lan1..lan3，MDIO 0xa/0xb/0xc/0xd）
#  - MT7603EN(2.4G) + MT7613AEN(5G)，共用 GPIO52 复位
#  - kernel 在裸 NAND 槽 kernel1(0x2200000)，rootfs 在 ubi_data 的 UBI 卷
#
# 与 zte_zxhn-z500.mk 的差别：这里的 kernel 要套一层 ZTE gen-B 头
# （480 字节，含 kernel 长度/CRC32，前 32 字节是槽标记 3333...dddd），
# 由 tools/zte_kernel_image.py 生成；sysupgrade 走 tar + nand_do_upgrade，
# 不走 Z500 那套 kernel2/openwrt/vendor_header 三写。

# 480 字节 ZTE gen-B 头；--no-pad 输出紧凑镜像，不填充到 32 MiB
define Build/zte-genb
	python3 $(TOPDIR)/tools/zte_kernel_image.py build $@ -o $@.new --no-pad --quiet
	mv $@.new $@
endef

ZTE_GM630_PACKAGES := \
	kmod-mt7603 kmod-mt7615e kmod-mt7663-firmware-ap \
	wpad-basic-mbedtls wireless-regdb \
	kmod-usb-dwc2 kmod-usb3 kmod-usb-dwc3 \
	kmod-usb-storage kmod-usb-ledtrig-usbport \
	kmod-fs-ext4 kmod-fs-vfat \
	kmod-mtd-rw nand-utils usbutils block-mount \
	luci-light luci-app-package-manager luci-theme-design \
	luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn luci-i18n-package-manager-zh-cn

define Device/zte_zxhn-gm630
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := ZXHN GM630
  DEVICE_DTS := zx279128s-zte-gm630
  SUPPORTED_DEVICES := zte,zxhn-gm630
  KERNEL_NAME := zImage
  KERNEL_LOADADDR := 0x40008000
  KERNEL_ENTRY := 0x40008000
  KERNEL_SIZE := 32768k

  # 量产：uImage 外套 ZTE gen-B 头，写 kernel1 裸槽
  KERNEL := kernel-bin | append-dtb | uImage none | zte-genb
  # 冒烟：裸 uImage，tftp 到 0x44000000 后 bootm
  KERNEL_INITRAMFS := kernel-bin | append-dtb | uImage-ramboot-zx128
  KERNEL_INITRAMFS_SUFFIX := .uImage

  # ubi_data 90 MiB（原 plugin_data）：rootfs squashfs + rootfs_data overlay
  IMAGE_SIZE := 92160k
  PAGESIZE := 2048
  BLOCKSIZE := 128k
  UBINIZE_OPTS := -E 5

  DEVICE_PACKAGES := $(ZTE_GM630_PACKAGES)
  IMAGES := sysupgrade.tar factory.ubi
  IMAGE/sysupgrade.tar := sysupgrade-tar | append-metadata
  IMAGE/factory.ubi := append-ubi | check-size $$$$(IMAGE_SIZE)
endef
TARGET_DEVICES += zte_zxhn-gm630
