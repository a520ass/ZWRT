# SPDX-License-Identifier: GPL-2.0-only
#
# ZTE ZXHN GM630（ZX279128S，512 MiB DDR3，256 MiB 并行 NAND）
#  - 4x 内置 GbE PHY（wan/lan1..lan3，MDIO 0xa/0xb/0xc/0xd）
#  - MT7603EN(2.4G) + MT7613AEN(5G)，共用 GPIO52 复位
#
# 镜像形态与 zte_zxhn-f673av9a.mk 一致（不再套 ZTE gen-B 头 / 写 kernel1 槽）：
#   2nd-uboot  2 MiB  @0x200000  二级 U-Boot，本 target 不产出、也不写它
#   kernel    16 MiB  @0x400000  裸 FIT(.itb)，U-Boot 侧 bootm <addr>#config-1
#   ubi       46 MiB  @0x1400000 动态 UBI（ubi0:rootfs + ubi0:rootfs_data）
# sysupgrade 走标准 nand_do_upgrade（CI_KERNPART=kernel / CI_UBIPART=ubi），
# 原厂 kernel0/kernel1/ubi_data 三块被回收成一个 kernel 裸槽 + 一个大 UBI。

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
  KERNEL_SIZE := 16384k
  KERNEL_SUFFIX := .itb
  # ITS 里的配置名，U-Boot 侧 bootm <addr>#config-1 对应
  DEVICE_DTS_CONFIG := config-1

  # zImage 本身已是自解压镜像，不再套一层压缩（fit none 只做容器）
  KERNEL := kernel-bin | fit none $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb
  # 冒烟/救砖：带 initrd 的 FIT，tftp 到 0x44000000 后 bootm <addr>#config-1
  KERNEL_INITRAMFS := kernel-bin | gzip | fit gzip $$(KDIR)/image-$$(firstword $$(DEVICE_DTS)).dtb with-initrd
  KERNEL_INITRAMFS_SUFFIX := .itb

  # kernel 16 MiB @0x400000；ubi 46 MiB @0x1400000（46 * 1024 = 47104 KiB）
  IMAGE_SIZE := 47104k
  PAGESIZE := 2048
  BLOCKSIZE := 128k
  UBINIZE_OPTS := -E 5

  DEVICE_PACKAGES := $(ZTE_GM630_PACKAGES)
  IMAGES := sysupgrade.bin factory.ubi
  IMAGE/sysupgrade.bin := sysupgrade-tar | append-metadata
  # 整盘 UBI（rootfs 卷 autoresize，首次启动由 fstools 建 rootfs_data），
  # 供 U-Boot 下 nand erase ubi + nand write 直接恢复
  IMAGE/factory.ubi := append-ubi
endef
TARGET_DEVICES += zte_zxhn-gm630
