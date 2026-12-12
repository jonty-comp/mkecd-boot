#!/bin/sh
# SPDX-License-Identifier: MIT
# Build the phase 4 test CD: FreeDOS 1.3 boot floppy + a fake OAKCDROM.SYS
# (which complains if it ever runs) + SHSUCDX + CHKBIG.COM, and BIG.BIN on the CD.
# usage: test/mkp4iso.sh <FreeDOS 144m/x86BOOT.img> <SHSUCDX.COM> <out.iso>
# needs nasm and mtools on PATH. Run from cdrom/.
set -e
boot=$1; cdx=$2; out=$3
w=$(mktemp -d)
nasm -f bin -o $w/CHKBIG.COM test/chkbig.asm
nasm -f bin -o $w/OAKCDROM.SYS test/fakeoak.asm
python3 -c "import struct,sys; open(sys.argv[1],'wb').write(b''.join(struct.pack('<I',i) for i in range(76800)))" $w/BIG.BIN
cp "$boot" $w/p4.img
mdel -i $w/p4.img ::/FDCONFIG.SYS ::/FDAUTO.BAT ::/SETUP.BAT
mcopy -i $w/p4.img test/p4/FDCONFIG.SYS test/p4/FDAUTO.BAT $w/OAKCDROM.SYS $w/CHKBIG.COM "$cdx" ::/
python3 tools/mkiso.py $w/p4.img "$out" $w/BIG.BIN
rm -rf $w
