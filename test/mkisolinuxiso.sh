#!/bin/bash
# SPDX-License-Identifier: MIT
# Build a no-emulation test CD: isolinux -> memdisk -> a 1.44 MB floppy image.
# usage: mkisolinuxiso.sh <syslinux-4.07 dir> <floppy.img> <out.iso>
# Needs xorriso. Use syslinux 4.x: memdisk under syslinux 5.x/6.x fails with
# "Booting kernel failed: Invalid argument" on these old BIOSes.
#   curl -LO https://mirrors.edge.kernel.org/pub/linux/utils/boot/syslinux/4.xx/syslinux-4.07.tar.xz
set -euo pipefail
SL=$1; IMG=$2; OUT=$3
T=$(mktemp -d)
mkdir -p "$T/isolinux"
cp "$SL/core/isolinux.bin" "$SL/memdisk/memdisk" "$T/isolinux/"
cp "$IMG" "$T/isolinux/fdboot.img"
cat > "$T/isolinux/isolinux.cfg" <<'CFG'
SAY isolinux running from the MKE CD (no emulation)
DEFAULT fd
TIMEOUT 30
PROMPT 1
LABEL fd
  KERNEL memdisk
  APPEND initrd=fdboot.img floppy
CFG
xorriso -as mkisofs -quiet -o "$OUT" -b isolinux/isolinux.bin -c isolinux/boot.cat \
    -no-emul-boot -boot-load-size 4 -boot-info-table "$T"
rm -rf "$T"
echo "$OUT"
