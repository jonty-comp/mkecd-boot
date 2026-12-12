#!/bin/bash
# SPDX-License-Identifier: MIT
# Build the MKECD option ROMs and test CDs. Needs nasm and python3.
# Settings: src/config.inc; override with e.g. NASMFLAGS="-DPOST_PORT=84h -DROM_SIZE_KB=8" ./build.sh
#
#   out/mkecd.bin          the boot ROM (ROM_SIZE_KB), for an EPROM or an emulator
#   out/mkecd-64k.bin      the same repeated to 64 KB, for a 27C512 / One ROM type 27512
#   out/mkecd-debug*.bin   the boot ROM with on-screen debug markers
#   out/MKECD.SYS          the DOS CD driver (also built into the ROM)
#   out/mkecd-probe*.bin   the diagnostic probe ROM
#   out/test-*.iso         test CDs
set -euo pipefail
cd "$(dirname "$0")"
command -v nasm >/dev/null || { echo "missing tool: nasm"; exit 1; }
NF=(-f bin -I src/ -I out/ ${NASMFLAGS:-})
mkdir -p out
rom() {   # rom <name> <source> [nasm flags...]: build, fix checksums, make the 64 KB image
    local name=$1 src=$2; shift 2
    nasm "${NF[@]}" "$@" -l out/$name.lst -o out/$name.raw $src
    python3 tools/mkrom.py out/$name.raw out/$name.bin out/$name-64k.bin
    rm -f out/$name.raw
}
rom mkecd-probe src/probe.asm
nasm "${NF[@]}" -l out/mkecdsys.lst -o out/MKECD.SYS src/mkecdsys.asm
rom mkecd src/mkecd.asm
rom mkecd-debug src/mkecd.asm -DDEBUG
# test CD: El Torito 1.44 MB floppy emulation with a sector-mapping test boot sector
nasm -f bin -o out/test-bootsect.bin test/bootsect.asm
python3 tools/mkiso.py out/test-bootsect.bin out/test-floppyemu.iso
# test CD: El Torito no emulation, 3 KB test loader
nasm -f bin -o out/test-noemu.bin test/noemu.asm
python3 tools/mkiso.py --noemu out/test-noemu.bin out/test-noemu.iso
# test ROM: a second option ROM hooking INT 19h (chaining test, see README)
nasm -f bin -o out/test-int19chain.raw test/int19chain.asm
python3 tools/mkrom.py out/test-int19chain.raw out/test-int19chain.bin out/test-int19chain-64k.bin >/dev/null
rm -f out/test-int19chain.raw
