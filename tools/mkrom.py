#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Fix an option ROM's checksum and make the One ROM image.

usage: mkrom.py <rom.bin> <out-rom.bin> <out-64k.bin>

A $PnP expansion header (pointer at 1Ah) gets its checksum; then the ROM's last byte is set so all bytes sum to 0 mod 256. The 64 KB image
repeats the ROM to fill a 27512, so it decodes correctly whichever upper
address lines the RTL8019AS drives (in 16 KB mode it holds BA14/BA15 high).
A ROM whose size doesn't divide 64 KB (e.g. 6 KB, to share a window with
another ROM via combine.py) is padded with FFh to the next power of two.
"""
import sys

src, out_rom, out_64k = sys.argv[1:4]
rom = bytearray(open(src, 'rb').read())
size = rom[2] * 512
if rom[0:2] != b'\x55\xaa' or size != len(rom):
    sys.exit(f'bad ROM header or size ({len(rom)} bytes, header says {size})')
if size % 2048:
    sys.exit('ROM size must be a multiple of 2 KB')
pnp = rom[0x1A] | rom[0x1B] << 8
if pnp and rom[pnp:pnp + 4] == b'$PnP':
    n = rom[pnp + 5] * 16
    rom[pnp + 9] = 0
    rom[pnp + 9] = (-sum(rom[pnp:pnp + n])) & 0xFF
    assert sum(rom[pnp:pnp + n]) & 0xFF == 0
rom[-1] = 0
rom[-1] = (-sum(rom)) & 0xFF
assert sum(rom) & 0xFF == 0
open(out_rom, 'wb').write(rom)
slot = 1 << (size - 1).bit_length()
open(out_64k, 'wb').write((bytes(rom) + b'\xff' * (slot - size)) * (65536 // slot))
print(f'{out_rom}: {size} bytes, checksum byte {rom[-1]:02X}; {out_64k}: {65536 // slot} copies')
