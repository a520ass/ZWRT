# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN F673AV9A（ZX279128S，512 MiB RAM，256 MiB SPI-NAND，GPON ONT）
#  - 4x 内置 GbE PHY（wan/lan1..lan3，MDIO 0xa/0xb/0xc/0xd）
#  - MT7603EN(2.4G) + MT7613AEN/MT7663(5G)，共用 GPIO52 复位
#  - kernel 写 kernel1(0x1a00000)，rootfs 在 ubi_data(0xbe00000) 的 UBI 卷
#
# 关键：原厂 U-Boot 不是取"裸 uImage"，而是从 kernel 槽里的 JFFS2 卷中
# 按文件名取 0uImage（槽内 +0x00000 是 0x140 字节 ZTE 头，+0x140 起是
# 0x00 填充到 +0x20000，然后是 JFFS2）。所以这里必须自己造一个 JFFS2 卷，
# 不能把 uImage 贴到某个偏移就完事 —— 由 tools/zte_zxhn-f673av9a_kernel_image.py
# 的 pack 子命令完成。

define Build/zte-zxhn-f673av9a-hdr
	python3 $(TOPDIR)/tools/zte_zxhn-f673av9a_kernel_image.py \
		pack $@ -o $@.new --jffs2-pad 0 --no-pad --quiet
	mv $@.new $@
endef

ZTE_ZXHN_F673AV9A_PACKAGES := \
	kmod-mt7603 kmod-mt7615e kmod-mt7663-firmware-ap \
	wpad-basic-mbedtls wireless-regdb \
	kmod-usb-dwc2 kmod-usb3 kmod-usb-dwc3 \
	kmod-usb-storage kmod-usb-ledtrig-usbport \
	kmod-fs-ext4 kmod-fs-vfat \
	kmod-mtd-rw nand-utils usbutils block-mount \
	luci-light luci-app-package-manager luci-theme-design \
	luci-i18n-base-zh-cn luci-i18n-firewall-zh-cn luci-i18n-package-manager-zh-cn

define Device/zte_zxhn-f673av9a
  DEVICE_VENDOR := ZTE
  DEVICE_MODEL := ZXHN F673AV9A
  DEVICE_DTS := zx279128s-zte-zxhn-f673av9a
  SUPPORTED_DEVICES := zte,zxhn-f673av9a
  KERNEL_NAME := zImage
  KERNEL_LOADADDR := 0x40008000
  KERNEL_ENTRY := 0x40008000
  KERNEL_SIZE := 32768k

  # 量产：uImage 塞进 JFFS2 卷，卷外套 0x140 字节 ZTE 头，写 kernel1
  KERNEL := kernel-bin | append-dtb | uImage none | \
	check-size $$$$(KERNEL_SIZE) | zte-zxhn-f673av9a-hdr
  # 冒烟：裸 uImage，tftp 到 0x44000000 后 bootm（kernel 会被重定位到 0x48008000）
  KERNEL_INITRAMFS := kernel-bin | append-dtb | uImage-ramboot-zx128
  KERNEL_INITRAMFS_SUFFIX := .uImage

  # kernel1 32 MiB；ubi_data 65 MiB
  IMAGE_SIZE := 66560k
  PAGESIZE := 2048
  BLOCKSIZE := 128k
  UBINIZE_OPTS := -E 5

  DEVICE_PACKAGES := $(ZTE_ZXHN_F673AV9A_PACKAGES)
  IMAGES := sysupgrade.tar factory.ubi
  IMAGE/sysupgrade.tar := sysupgrade-tar | append-metadata
  IMAGE/factory.ubi := append-ubi | check-size $$$$(IMAGE_SIZE)
endef
TARGET_DEVICES += zte_zxhn-f673av9a
