# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN F673AV9A（ZX279128S，512 MiB RAM，256 MiB SPI-NAND，GPON ONT）
#  - 4x 内置 GbE PHY（wan/lan1..lan3，MDIO 0xa/0xb/0xc/0xd）
#  - MT7603EN(2.4G) + MT7613AEN/MT7663(5G)，共用 GPIO52 复位
#
# 镜像形态照 a520ass/ZWRT 的 zte nand-ubi 模板（参考 ZXHN F7015MV3）：
#   kernel  16 MiB 裸 FIT(.itb) @0x1a00000，U-Boot 直接 bootm <addr>#config-1
#   ubi    213 MiB 动态 UBI @0x2a00000（ubi0:rootfs squashfs +
#          ubi0:rootfs_data ubifs，由平台脚本在 sysupgrade 时建卷）
# 即不再走"ZTE 0x140 头 + JFFS2 卷里取 0uImage"的老内核槽，也不再单独
# 占 ubi_data：kernel2/osgi1/osgi2/plugin_data 全部回收进一个大 UBI。
# 前提是 2ndstage U-Boot 支持读裸 kernel 分区 + bootm FIT（见 dts 注释）。

ZTE_ZXHN_F673AV9A_PACKAGES := \
	kmod-mt7603 kmod-mt7615e kmod-mt7663-firmware-ap \
	wpad-basic-mbedtls wireless-regdb \
	kmod-usb-dwc2 kmod-usb3 kmod-usb-dwc3 kmod-usb-dwc3-generic-plat \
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
  KERNEL_SIZE := 16384k
  KERNEL_SUFFIX := .itb
  # ITS 里的配置名，U-Boot 侧 bootm <addr>#config-1 对应
  DEVICE_DTS_CONFIG := config-1

  # zImage 本身已是自解压镜像，不再套一层压缩（fit none 只做容器）
  KERNEL := kernel-bin | fit none $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb
  # 冒烟/救砖：带 initrd 的 FIT，tftp 到 0x44000000 后 bootm <addr>#config-1。
  # zImage 落在 0x42800040（不压、不落在自己的
  # 解压目标 0x40008000 上），内核仍解压到 0x40008000，与老 ramboot 同形态
  KERNEL_INITRAMFS := kernel-bin | fit-ramboot none $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd
  KERNEL_INITRAMFS_SUFFIX := .itb

  # kernel 16 MiB；ubi 213 MiB（0x2a00000..0xff00000）
  IMAGE_SIZE := 218112k
  PAGESIZE := 2048
  BLOCKSIZE := 128k
  UBINIZE_OPTS := -E 5

  DEVICE_PACKAGES := $(ZTE_ZXHN_F673AV9A_PACKAGES)
  IMAGES := sysupgrade.bin factory.ubi
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
  # 整盘 UBI（rootfs 卷 autoresize，首次启动由 fstools 建 rootfs_data），
  # 供 U-Boot 下 nand erase ubi + nand write 直接恢复
  IMAGE/factory.ubi := append-ubi
endef
TARGET_DEVICES += zte_zxhn-f673av9a
