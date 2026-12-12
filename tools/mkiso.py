#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
"""Build a minimal bootable ISO 9660 image with El Torito floppy emulation
(or no emulation, with --noemu).

usage: mkiso.py [--noemu] <bootsect.bin | floppy.img | loader.bin> <out.iso> [extra files ...]

With --noemu the boot file is a no-emulation boot image, loaded whole (its
size rounded up to 512 bytes is the catalog's sector count) at 07C0h:0000.

Extra files go in the root directory (8.3 names, upper-cased). The boot
image is also visible as BOOT.IMG.

Given a whole floppy image (1.2, 1.44 or 2.88 MB) it is used as is, with the
matching El Torito media type. Given a 512-byte boot sector, a 1.44 MB test
image is built around it:

The 1.44 MB floppy image is the 512-byte boot sector followed by sectors whose
first bytes are an ASCII marker "floppy LBA nnnn (C/H/S c/h/s)", so a test
boot sector can check the emulation's sector mapping. The ISO also holds
README.TXT so it can be mounted and listed normally.

Layout (2048-byte sectors): 16 PVD, 17 El Torito boot record, 18 terminator,
19 boot catalog, 20 root directory, 21/22 path tables (L/M), 23 README.TXT,
24.. floppy image.
"""
import os, struct, sys

SECTOR = 2048
args = sys.argv[1:]
noemu = args[0] == '--noemu'
if noemu:
    args = args[1:]
boot = open(args[0], 'rb').read()
MEDIA = {1228800: 1, 1474560: 2, 2949120: 3}
load_count = 1
if noemu:
    load_count = (len(boot) + 511) // 512
    floppy = bytearray(boot).ljust((len(boot) + SECTOR - 1) // SECTOR * SECTOR, b'\0')
    media = 0
elif len(boot) in MEDIA:
    floppy = bytearray(boot)
    media = MEDIA[len(boot)]
else:
    assert len(boot) == 512 and boot[510:] == b'\x55\xaa'
    # 1.44 MB floppy: 80 cylinders, 2 heads, 18 sectors
    floppy = bytearray(boot)
    for lba in range(1, 2880):
        c, rem = divmod(lba, 36)
        h, s = divmod(rem, 18)
        marker = f'floppy LBA {lba} (C/H/S {c}/{h}/{s + 1})'.encode() + b'\0'
        floppy += marker.ljust(512, b'\0')
    media = 2
assert len(floppy) % SECTOR == 0

readme = (b'MKECD test ISO: El Torito no emulation.\r\n' if noemu else
          b'MKECD test ISO: El Torito 1.44 MB floppy emulation.\r\n')

LBA_PVD, LBA_BR, LBA_TERM, LBA_CAT, LBA_ROOT, LBA_PTL, LBA_PTM, LBA_README = range(16, 24)
LBA_FLOPPY = 24
lba = LBA_FLOPPY + len(floppy) // SECTOR
extras = []                                     # (iso name, lba, data)
for path in args[2:]:
    data = open(path, 'rb').read()
    name = os.path.basename(path).upper().encode() + b';1'
    extras.append((name, lba, data))
    lba += (len(data) + SECTOR - 1) // SECTOR
total = lba


def both16(v): return struct.pack('<H', v) + struct.pack('>H', v)
def both32(v): return struct.pack('<I', v) + struct.pack('>I', v)


DATE7 = bytes([126, 12, 10, 0, 0, 0, 0])        # 2026-12-10 00:00:00 GMT


def dirrec(name, lba, size, isdir):
    body = (bytes([0]) + both32(lba) + both32(size) + DATE7 +
            bytes([2 if isdir else 0, 0, 0]) + both16(1) + bytes([len(name)]) + name)
    if (len(body) + 1) % 2:
        body += b'\0'                           # pad to even; the length byte includes it
    return bytes([len(body) + 1]) + body


def sector(b):
    assert len(b) <= SECTOR
    return b.ljust(SECTOR, b'\0')


files = [(b'README.TXT;1', LBA_README, len(readme)), (b'BOOT.IMG;1', LBA_FLOPPY, len(floppy))]
files += [(n, l, len(d)) for n, l, d in extras]
root = dirrec(b'\0', LBA_ROOT, SECTOR, True) + dirrec(b'\1', LBA_ROOT, SECTOR, True)
for n, l, s in sorted(files):
    root += dirrec(n, l, s, False)

pt_l = bytes([1, 0]) + struct.pack('<I', LBA_ROOT) + struct.pack('<H', 1) + b'\0\0'
pt_m = bytes([1, 0]) + struct.pack('>I', LBA_ROOT) + struct.pack('>H', 1) + b'\0\0'
pt_size = 10

ascii_date = b'2026121000000000\0'
pvd = bytearray(SECTOR)
pvd[0:7] = b'\x01CD001\x01'
pvd[8:40] = b'MKECD'.ljust(32)
pvd[40:72] = b'MKECD_TEST'.ljust(32)
pvd[80:88] = both32(total)
pvd[120:124] = both16(1)
pvd[124:128] = both16(1)
pvd[128:132] = both16(SECTOR)
pvd[132:140] = both32(pt_size)
pvd[140:144] = struct.pack('<I', LBA_PTL)
pvd[148:152] = struct.pack('>I', LBA_PTM)
pvd[156:190] = dirrec(b'\0', LBA_ROOT, SECTOR, True)
pvd[190:318] = b' ' * 128
pvd[318:446] = b'MKECD'.ljust(128)
pvd[446:574] = b' ' * 128
pvd[574:702] = b'MKECD MKISO.PY'.ljust(128)
pvd[702:813] = b' ' * 111
for off in (813, 830, 847, 864):
    pvd[off:off + 17] = ascii_date if off < 847 else b'0' * 16 + b'\0'
pvd[881] = 1

br = bytearray(SECTOR)
br[0:7] = b'\x00CD001\x01'
br[7:39] = b'EL TORITO SPECIFICATION'.ljust(32, b'\0')
br[0x47:0x4B] = struct.pack('<I', LBA_CAT)

term = sector(b'\xffCD001\x01')

val = bytearray(32)
val[0] = 1                                      # validation entry, platform 0 = x86
val[4:28] = b'MKECD'.ljust(24, b'\0')
val[30:32] = b'\x55\xaa'
csum = (-sum(struct.unpack('<16H', bytes(val)))) & 0xFFFF
val[28:30] = struct.pack('<H', csum)
assert sum(struct.unpack('<16H', bytes(val))) & 0xFFFF == 0
default = bytearray(32)
default[0] = 0x88                               # bootable
default[1] = media                              # 0 = no emulation, 1/2/3 = 1.2/1.44/2.88 MB floppy
default[2:4] = struct.pack('<H', 0)             # load segment 0 -> 07C0h
default[6:8] = struct.pack('<H', load_count)    # 512-byte sectors to load (no emulation only)
default[8:12] = struct.pack('<I', LBA_FLOPPY)
catalog = sector(bytes(val) + bytes(default))

iso = bytearray(SECTOR * 16)
iso += pvd + br + term + catalog + sector(root) + sector(pt_l) + sector(pt_m) + sector(readme)
assert len(iso) == LBA_FLOPPY * SECTOR
iso += floppy
for n, l, d in extras:
    assert len(iso) == l * SECTOR
    iso += d.ljust((len(d) + SECTOR - 1) // SECTOR * SECTOR, b'\0')
assert len(iso) == total * SECTOR
open(args[1], 'wb').write(iso)
print(f'{args[1]}: {total} sectors; catalog at LBA {LBA_CAT}, floppy image at LBA {LBA_FLOPPY}')
