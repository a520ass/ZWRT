# SPDX-License-Identifier: GPL-2.0-only

PART_NAME=firmware
REQUIRE_IMAGE_METADATA=1
# stage2 switches to a RAM rootfs before running platform_check_image() and
# platform_do_upgrade(); copy the helpers not present in the default RAMFS list.
RAMFS_COPY_BIN="sha256sum mktemp head nanddump flash_erase nandwrite ubidetach ubiattach ubiformat"

#   - ZTE ZXHN Z500 (zte,zxhn-z500): single sysupgrade tar carrying the raw
#     mtd8 kernel2 payload, mtd9 openwrt squashfs and mtd13 vendor_header;
#     written kernel2 -> rootfs -> vendor_header with read-back checks while
#     Bootloader, kernel1, rootfs_data, slot_b and slot_c are left untouched.
# ZTE ZXHN Z500 (ZX279128S): raw NAND with a legacy uImage in mtd8 "kernel2"
# and a squashfs in mtd9 "openwrt".  A single sysupgrade tar carries the full
# 0x380000-byte kernel2 payload (32-byte ZTE slot marker + uImage), the squashfs
# root and the 512-byte mtd13 "vendor_header" whose +0x3c field is the crc32
# U-Boot checks against kernel2.  Write kernel2 -> rootfs -> vendor_header:
# after kernel2 is written the old header still carries the previous CRC, so
# any reset before the final vendor_header write makes U-Boot reject the trial
# slot and fall back to the stock slot instead of booting a mismatched
# kernel/rootfs pair.  Bootloader, kernel1, rootfs_data, slot_b and slot_c
# are never written.
ZTE_Z500_BOARD_DIR="sysupgrade-zte_zxhn-z500"
ZTE_Z500_KERNEL_SIZE=$((0x380000))
ZTE_Z500_ROOT_MAX=$((0x800000))
ZTE_Z500_VHDR_SIZE=512
ZTE_Z500_TMPDIR="/tmp/zx500-upgrade"

ZTE_Z500_KERNEL_CRC_LEN=$((0x37fdcc))

# Same write-permission check as target/linux/zte/base-files/lib/upgrade/platform.sh.
zte_mtd_is_writeable() {
	local idx="$1" flags

	[ -n "$idx" ] && [ -r "/sys/class/mtd/mtd${idx}/flags" ] || return 1
	flags="$(cat "/sys/class/mtd/mtd${idx}/flags" 2>/dev/null)"
	[ -n "$flags" ] && [ $(( flags & 0x400 )) -ne 0 ]
}

# gzip's trailer stores the IEEE/zlib CRC32 of its input in little-endian
# byte order, matching the on-flash vendor_header fields.  BusyBox gzip is
# always present in the base rootfs, so this avoids a separate crc32 applet.
zte_z500_crc32_pipe() {
	gzip -c | tail -c 8 | dd bs=1 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"'
}

zte_z500_check_part() {
	local name="$1" want_size="$2" want_ofs="$3"
	local idx size ofs

	ZTE_Z500_IDX=""
	idx="$(find_mtd_index "$name")"
	case "$idx" in
	""|*[!0-9]*)
		v "ZXHN Z500: \"$name\" MTD partition not found (or not unique)"
		return 1
		;;
	esac

	size="$(sed -n "s/^mtd${idx}: \([0-9a-fA-F]*\) .*/\1/p" /proc/mtd)"
	if [ -z "$size" ] || [ $((0x$size)) -ne $((want_size)) ]; then
		v "ZXHN Z500: mtd${idx} \"$name\" size 0x${size:-?} is not $want_size"
		return 1
	fi

	ofs="$(cat "/sys/class/mtd/mtd${idx}/offset" 2>/dev/null)"
	case "$ofs" in
	""|*[!0-9]*)
		v "ZXHN Z500: cannot read the offset of mtd${idx} \"$name\""
		return 1
		;;
	esac
	if [ "$ofs" -ne $((want_ofs)) ]; then
		v "ZXHN Z500: mtd${idx} \"$name\" offset $ofs is not $((want_ofs)) ($want_ofs)"
		return 1
	fi

	if ! zte_mtd_is_writeable "$idx" || [ ! -c "/dev/mtd${idx}" ]; then
		v "ZXHN Z500: mtd${idx} \"$name\" is read-only or has no /dev node"
		return 1
	fi

	ZTE_Z500_IDX="$idx"
}

# Sets ZTE_Z500_KMTD, ZTE_Z500_RMTD and ZTE_Z500_VMTD.
zte_z500_check_layout() {
	ZTE_Z500_KMTD=""
	ZTE_Z500_RMTD=""
	ZTE_Z500_VMTD=""

	zte_z500_check_part kernel2 0x380000 0x2000000 || return 1
	ZTE_Z500_KMTD="$ZTE_Z500_IDX"
	zte_z500_check_part openwrt 0x800000 0x3400000 || return 1
	ZTE_Z500_RMTD="$ZTE_Z500_IDX"
	zte_z500_check_part vendor_header 0x20000 0x33e0000 || return 1
	ZTE_Z500_VMTD="$ZTE_Z500_IDX"
}

# Read a byte range from a file inside the sysupgrade tar as lowercase hex.
zte_z500_tar_hex() {
	local img="$1" cmd="$2" path="$3" skip="$4" count="$5"

	($cmd < "$img" | tar xOf - "$path" 2>/dev/null | \
		dd bs=1 skip="$skip" count="$count" 2>/dev/null | \
		hexdump -v -n "$count" -e '1/1 "%02x"') 2>/dev/null
}

zte_z500_check_image() {
	local img="$1"
	local cmd ftype ksz kmagic umagic rsz rtype vsz vmagic vklen
	local vtmp k_crc hcrc1 hcrc2 v_crc

	zte_z500_check_layout || {
		v "ZXHN Z500: flash layout is not the 14-MTD kernel2/openwrt layout; refusing"
		return 1
	}

	cmd="$(identify_if_gzip "$img")cat"
	ftype="$(identify "$img" "$cmd" "")"
	case "$ftype" in
	fit|ubi|ubifs|squashfs)
		v "ZXHN Z500: refusing a bare $ftype image; use the *-squashfs-sysupgrade.bin"
		return 1
		;;
	esac

	if ! ($cmd < "$img" | tar tf - 2>/dev/null) | grep -qx "$ZTE_Z500_BOARD_DIR/"; then
		v "ZXHN Z500: not a sysupgrade tar for this board (no $ZTE_Z500_BOARD_DIR/)"
		return 1
	fi

	nand_verify_tar_file "$img" "$cmd" || {
		v "ZXHN Z500: sysupgrade tar is damaged"
		return 1
	}

	if ! ($cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/CONTROL" 2>/dev/null) | \
			grep -qx "BOARD=zte_zxhn-z500"; then
		v "ZXHN Z500: missing or mismatched CONTROL"
		return 1
	fi

	ksz="$( ($cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/kernel" 2>/dev/null | wc -c) 2>/dev/null )"
	case "$ksz" in
	""|*[!0-9]*) ksz=0 ;;
	esac
	if [ "$ksz" -ne "$ZTE_Z500_KERNEL_SIZE" ]; then
		v "ZXHN Z500: kernel is $ksz bytes, expected full mtd8 kernel2 payload ($ZTE_Z500_KERNEL_SIZE bytes)"
		return 1
	fi

	kmagic="$(zte_z500_tar_hex "$img" "$cmd" "$ZTE_Z500_BOARD_DIR/kernel" 0 4)"
	if [ "$kmagic" != "33333333" ]; then
		v "ZXHN Z500: kernel2 payload has no ZTE slot marker (${kmagic:-missing})"
		return 1
	fi

	umagic="$(zte_z500_tar_hex "$img" "$cmd" "$ZTE_Z500_BOARD_DIR/kernel" 32 4)"
	if [ "$umagic" != "27051956" ]; then
		v "ZXHN Z500: kernel2 payload has no legacy uImage header at +0x20 (${umagic:-missing})"
		return 1
	fi

	rsz="$( ($cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/root" 2>/dev/null | wc -c) 2>/dev/null )"
	rtype="$(identify_tar "$img" "$cmd" "$ZTE_Z500_BOARD_DIR/root")"
	case "$rsz" in
	""|*[!0-9]*) rsz=0 ;;
	esac
	if [ "$rsz" -le 0 ] || [ "$rsz" -gt "$ZTE_Z500_ROOT_MAX" ] || \
			[ "$rtype" != "squashfs" ]; then
		v "ZXHN Z500: root in the image is not squashfs or exceeds mtd9 (${rtype:-missing}, $rsz bytes)"
		return 1
	fi

	vsz="$( ($cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/vendor_header" 2>/dev/null | wc -c) 2>/dev/null )"
	case "$vsz" in
	""|*[!0-9]*) vsz=0 ;;
	esac
	if [ "$vsz" -ne "$ZTE_Z500_VHDR_SIZE" ]; then
		v "ZXHN Z500: vendor_header is $vsz bytes, expected $ZTE_Z500_VHDR_SIZE"
		return 1
	fi

	vmagic="$(zte_z500_tar_hex "$img" "$cmd" "$ZTE_Z500_BOARD_DIR/vendor_header" 244 16)"
	if [ "$vmagic" != "333333336666666699999999cccccccc" ]; then
		v "ZXHN Z500: vendor_header has an unexpected slot marker (${vmagic:-missing})"
		return 1
	fi

	vklen="$(zte_z500_tar_hex "$img" "$cmd" "$ZTE_Z500_BOARD_DIR/vendor_header" 52 4)"
	if [ "$vklen" != "ccfd3700" ]; then
		v "ZXHN Z500: vendor_header kernel CRC length is not 0x37fdcc (${vklen:-missing})"
		return 1
	fi


	# Verify the payload CRCs before accepting the image.  +0x3c is
	# crc32(kernel2[0x20 : 0x20 + 0x37fdcc]); +0xa4 and +0x1fc are the
	# header CRCs over the first 0xa4 and 0x1fc bytes.
	vtmp="$(mktemp /tmp/zx500-vhdr.XXXXXX)" || {
		v "ZXHN Z500: cannot create temporary file for CRC validation"
		return 1
	}
	if ! ($cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/vendor_header" > "$vtmp" 2>/dev/null); then
		rm -f "$vtmp"
		v "ZXHN Z500: cannot extract vendor_header for CRC validation"
		return 1
	fi

	v_crc="$(dd if="$vtmp" bs=1 skip=60 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"')"
	k_crc="$( ($cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/kernel" 2>/dev/null | \
		tail -c +33 | head -c "$ZTE_Z500_KERNEL_CRC_LEN" | \
		zte_z500_crc32_pipe) 2>/dev/null )"
	if [ -z "$k_crc" ] || [ "$k_crc" != "$v_crc" ]; then
		rm -f "$vtmp"
		v "ZXHN Z500: kernel2 CRC32 $k_crc does not match vendor_header $v_crc"
		return 1
	fi

	hcrc1="$(head -c 164 "$vtmp" | zte_z500_crc32_pipe)"
	v_crc="$(dd if="$vtmp" bs=1 skip=164 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"')"
	if [ "$hcrc1" != "$v_crc" ]; then
		rm -f "$vtmp"
		v "ZXHN Z500: vendor_header CRC1 $hcrc1 does not match $v_crc"
		return 1
	fi

	hcrc2="$(head -c 508 "$vtmp" | zte_z500_crc32_pipe)"
	v_crc="$(dd if="$vtmp" bs=1 skip=508 count=4 2>/dev/null | \
		hexdump -v -n 4 -e '1/1 "%02x"')"
	if [ "$hcrc2" != "$v_crc" ]; then
		rm -f "$vtmp"
		v "ZXHN Z500: vendor_header CRC2 $hcrc2 does not match $v_crc"
		return 1
	fi
	rm -f "$vtmp"

	return 0
}

# Write one raw MTD partition with erase + bad-block-aware write + read-back,
# retrying up to three times.  Never touches any other partition.
zte_z500_write_part() {
	local name="$1" idx="$2" file="$3" size="$4" sha="$5"
	local dev="/dev/mtd${idx}" try=1 actual

	while :; do
		v "ZXHN Z500: erasing $dev ($name)..."
		if flash_erase "$dev" 0 0; then
			v "ZXHN Z500: writing $name ($size bytes) to $dev, try $try/3..."
			if nandwrite -p "$dev" "$file"; then
				sync
				actual="$(nanddump -q --bb=skipbad "$dev" 2>/dev/null | \
					head -c "$size" | sha256sum | cut -d' ' -f1)"
				if [ "$actual" = "$sha" ]; then
					return 0
				fi
				v "ZXHN Z500: $name read-back SHA-256 mismatch (got ${actual:-none}, want $sha)"
			else
				v "ZXHN Z500: nandwrite $dev failed"
			fi
		else
			v "ZXHN Z500: flash_erase $dev failed"
		fi

		[ "$try" -ge 3 ] && return 1
		try=$((try + 1))
		v "ZXHN Z500: retrying $name write ($try/3)..."
	done
}

# Called only after at least one partition may have been modified.  Stay up
# with a serial shell instead of returning so do_stage2 cannot reboot a
# half-written flash.
zte_z500_hold() {
	local msg="$*"

	v "ZXHN Z500: $msg"
	v "ZXHN Z500: flash may be half written; NOT rebooting."
	v "ZXHN Z500: image kept at $ZTE_Z500_IMG; extracted files in $ZTE_Z500_TMPDIR"
	v "ZXHN Z500: serial recovery: re-run sysupgrade after fixing the image, or restore kernel2/openwrt/vendor_header over U-Boot/TFTP"
	echo "ZXHN Z500 sysupgrade: $msg; flash may be half written, not rebooting" > /dev/kmsg 2>/dev/null
	sync

	while :; do
		if [ -c /dev/console ]; then
			/bin/busybox ash < /dev/console > /dev/console 2>&1
		fi
		sleep 10
	done
}

zte_z500_do_upgrade() {
	local img="$1"
	local cmd ktmp rtmp vtmp ksha rsha vsha rsz

	# Static validation first: any failure here leaves flash untouched.
	zte_z500_check_image "$img" || {
		v "ZXHN Z500: image validation failed; flash untouched"
		return 1
	}

	cmd="$(identify_if_gzip "$img")cat"
	ZTE_Z500_IMG="$img"
	rm -rf "$ZTE_Z500_TMPDIR"
	mkdir -p "$ZTE_Z500_TMPDIR" || {
		v "ZXHN Z500: cannot create $ZTE_Z500_TMPDIR; flash untouched"
		return 1
	}
	ktmp="$ZTE_Z500_TMPDIR/kernel2.bin"
	rtmp="$ZTE_Z500_TMPDIR/root.squashfs"
	vtmp="$ZTE_Z500_TMPDIR/vendor_header.bin"

	if ! $cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/root" > "$rtmp" || \
	   [ ! -s "$rtmp" ]; then
		rm -rf "$ZTE_Z500_TMPDIR"
		v "ZXHN Z500: cannot extract rootfs; flash untouched"
		return 1
	fi
	if ! $cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/kernel" > "$ktmp" || \
	   [ ! -s "$ktmp" ]; then
		rm -rf "$ZTE_Z500_TMPDIR"
		v "ZXHN Z500: cannot extract kernel2; flash untouched"
		return 1
	fi
	if ! $cmd < "$img" | tar xOf - "$ZTE_Z500_BOARD_DIR/vendor_header" > "$vtmp" || \
	   [ ! -s "$vtmp" ]; then
		rm -rf "$ZTE_Z500_TMPDIR"
		v "ZXHN Z500: cannot extract vendor_header; flash untouched"
		return 1
	fi

	rsz="$(wc -c < "$rtmp")"
	ksha="$(sha256sum "$ktmp" | cut -d' ' -f1)"
	rsha="$(sha256sum "$rtmp" | cut -d' ' -f1)"
	vsha="$(sha256sum "$vtmp" | cut -d' ' -f1)"

	# 1. kernel2 first (mtd8).  Once it is written, its CRC no longer
	#    matches the old vendor header, so a reset before step 3 makes
	#    U-Boot reject the trial slot and fall back to the stock slot.
	zte_z500_write_part kernel2 "$ZTE_Z500_KMTD" "$ktmp" "$ZTE_Z500_KERNEL_SIZE" "$ksha" || \
		zte_z500_hold "writing kernel2 (mtd$ZTE_Z500_KMTD) failed"

	# 2. rootfs second (mtd9 openwrt).  The old vendor header still rejects
	#    the new kernel, so a power cut here cannot boot a new rootfs with
	#    the old kernel.
	zte_z500_write_part openwrt "$ZTE_Z500_RMTD" "$rtmp" "$rsz" "$rsha" || \
		zte_z500_hold "writing rootfs (mtd$ZTE_Z500_RMTD openwrt) failed"

	# 3. vendor_header last (mtd13): commits the kernel2 CRC atomically.
	zte_z500_write_part vendor_header "$ZTE_Z500_VMTD" "$vtmp" "$ZTE_Z500_VHDR_SIZE" "$vsha" || \
		zte_z500_hold "writing vendor_header (mtd$ZTE_Z500_VMTD) failed"

	rm -rf "$ZTE_Z500_TMPDIR"

	if [ "${SAVE_CONFIG:-1}" -eq 0 ]; then
		local dmts
		dmts="$(find_mtd_index rootfs_data)"
		if [ -n "$dmts" ] && [ -c "/dev/mtd$dmts" ]; then
			v "ZXHN Z500: sysupgrade -n requested; wiping rootfs_data (mtd$dmts)"
			command -v ubidetach >/dev/null 2>&1 && ubidetach -m "$dmts" >/dev/null 2>&1 || true
			flash_erase -q "/dev/mtd$dmts" 0 0 || v "ZXHN Z500: warning: rootfs_data erase returned $?"
		fi
	fi

	v "ZXHN Z500: sysupgrade done, kernel2 sha256 $ksha verified"
	sync
	return 0
}

# --- GM630 / F673AV9A: kernel 写裸 FIT 槽 + rootfs 写同一个动态 UBI 的
# ubi0:rootfs 卷（squashfs，ubiblock 挂载），overlay 是 ubi0:rootfs_data。
# 两块板都不再有 ZTE 0x140/gen-B 头、也没有 JFFS2 内核槽，检查/刷写逻辑共用，
# 只有 board 名和两个分区名不同（两边都叫 kernel / ubi）：
#   GM630    kernel @0x400000  16 MiB，ubi = mtd-concat 205.375 MiB
#            （ubiconcat0 46 MiB @0x1400000 + ubiconcat1 159.375 MiB @0x6000000）
#   F673AV9A kernel @0x1a00000 16 MiB，ubi @0x2a00000 213 MiB
ZX_NAND_UBI_KERNEL_MAX=$((0x1000000))	# 两块板的 kernel 分区都是 16 MiB

# 从 initramfs 首次刷写/恢复时，ubi（GM630 上是 mtd-concat 拼出来的逻辑设备）
# 里可能还是原厂裸数据（GM630 的 kernel1 槽 + osgi/osgi1/plugin_data，F673 的
# kernel2/osgi1/osgi2/plugin_data）或一个旧 UBI，先整块 ubiformat，让
# nand_upgrade_prepare_ubi() 从干净的容器开始建卷。
# 已运行在新系统上（rootfs_type="ubi"）时不动，交给它原地重建卷。
zx_nand_ubi_initramfs_prepare() {
	local ubipart="$1"
	local mtdnum

	[ "$(rootfs_type)" = "tmpfs" ] || return 0

	mtdnum="$(find_mtd_index "$ubipart")"
	[ -n "$mtdnum" ] || {
		echo "unable to find mtd partition $ubipart"
		return 1
	}

	ubidetach -m "$mtdnum" 2>/dev/null || :
	ubiformat "/dev/mtd$mtdnum" -y || {
		echo "failed to format $ubipart"
		return 1
	}
	return 0
}

zx_nand_ubi_check_image() {
	local board="$1" tar_file="$2"
	local board_dir magic ksz fs

	# Verifies the tar/CONTROL structure and that root is a known type.
	nand_do_platform_check "$board" "$tar_file" || return 1

	board_dir="$(tar tf "$tar_file" | grep -m 1 '^sysupgrade-.*/$')"
	board_dir="${board_dir%/}"

	# kernel 必须是 FIT/ITB（0xd00dfeed 魔数），U-Boot 直接 bootm <addr>#config-1
	magic="$(tar xOf "$tar_file" "$board_dir/kernel" 2>/dev/null | \
		dd bs=4 count=1 2>/dev/null | hexdump -v -e '4/1 "%02x"')"
	[ "$magic" = "d00dfeed" ] || {
		echo "Invalid image: kernel is not a FIT (.itb)"
		return 1
	}

	ksz="$( (tar xOf "$tar_file" "$board_dir/kernel" 2>/dev/null | wc -c) 2>/dev/null )"
	case "$ksz" in
	""|*[!0-9]*) ksz=0 ;;
	esac
	if [ "$ksz" -le 0 ] || [ "$ksz" -gt "$ZX_NAND_UBI_KERNEL_MAX" ]; then
		echo "Invalid image: kernel FIT is $ksz bytes, kernel partition is $ZX_NAND_UBI_KERNEL_MAX"
		return 1
	fi

	# root 必须是 squashfs（写进 UBI 的 rootfs 卷）
	fs="$(identify_tar "$tar_file" cat "$board_dir/root")"
	[ "$fs" = "squashfs" ] || {
		echo "Invalid image: expected squashfs for the UBI rootfs volume"
		return 1
	}
	return 0
}

zx_nand_ubi_do_upgrade() {
	local board="$1" tar_file="$2" kernpart="$3" ubipart="$4"

	zx_nand_ubi_check_image "$board" "$tar_file" || nand_do_upgrade_failed
	zx_nand_ubi_initramfs_prepare "$ubipart" || nand_do_upgrade_failed

	CI_KERNPART="$kernpart"
	CI_UBIPART="$ubipart"
	CI_ROOTPART="rootfs"

	nand_do_upgrade "$tar_file"
}

GM630_KERNPART="kernel"
GM630_UBIPART="ubi"
gm630_check_image() { zx_nand_ubi_check_image zte_zxhn-gm630 "$1"; }
gm630_do_upgrade() {
	zx_nand_ubi_do_upgrade zte_zxhn-gm630 "$1" "$GM630_KERNPART" "$GM630_UBIPART"
}

F673_KERNPART="kernel"
F673_UBIPART="ubi"
f673_check_image() { zx_nand_ubi_check_image zte_zxhn-f673av9a "$1"; }
f673_do_upgrade() {
	zx_nand_ubi_do_upgrade zte_zxhn-f673av9a "$1" "$F673_KERNPART" "$F673_UBIPART"
}
zxhn_f673av9a_check_image() { f673_check_image "$1"; }
zxhn_f673av9a_do_upgrade()  { f673_do_upgrade "$1"; }

platform_check_image() {
	[ "$#" -gt 1 ] && return 1

	case "$(board_name)" in
	zte,zxhn-z500)
		zte_z500_check_image "$1"
		;;
	zte,zxhn-gm630)
		gm630_check_image "$1"
		;;
	zte,zxhn-f673av9a)
		zxhn_f673av9a_check_image "$1"
		;;
	*)
		v "Unsupported zx279128 board: $(board_name)"
		return 1
		;;
	esac
}

platform_do_upgrade() {
	case "$(board_name)" in
	zte,zxhn-z500)
		# Returns only if flash was not touched; on mid-write failure
		# zte_z500_hold pauses instead of letting stage2 reboot.
		zte_z500_do_upgrade "$1"
		;;
	zte,zxhn-gm630)
		gm630_do_upgrade "$1"
		;;
	zte,zxhn-f673av9a)
		zxhn_f673av9a_do_upgrade "$1"
		;;
	*)
		default_do_upgrade "$1"
		;;
	esac
}
