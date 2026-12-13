; config.inc - build-time settings for the MKECD option ROMs.
; Override any of these on the command line, e.g.
;   NASMFLAGS="-DPOST_PORT=84h -DROM_SIZE_KB=8" ./build.sh
; SPDX-License-Identifier: MIT

; ROM size in KB: a multiple of 2. The boot ROM needs about 6 KB, so 6 or 8
; is enough. Use whatever window your boot-ROM socket decodes (an
; RTL8019AS's smallest boot-ROM window is 16 KB), or 6 to share a window
; with another ROM (see the README).
%ifndef ROM_SIZE_KB
%define ROM_SIZE_KB 16
%endif

; POST code port (progress codes, see the README). 80h is the usual one;
; some vendors use another, e.g. 84h. 0 = don't write POST codes.
%ifndef POST_PORT
%define POST_PORT 80h
%endif

; CD interface I/O bases to probe, in order (Creative cards: SB base + 10h).
%ifndef CD_PORTS
%define CD_PORTS 230h, 250h, 260h, 270h
%endif

; INT 19h path (non-BBS BIOS): how long the "S skips" prompt waits, in 10 ms.
%ifndef BOOT_WAIT_10MS
%define BOOT_WAIT_10MS 200
%endif

; Older-BIOS path: where init saves the INT 19h vector it replaces, so the
; boot prompt chains to it (another option ROM's hook, or the BIOS). 6 bytes
; at 40:INT19_SLOT, in the BDA's inter-application area (40:F0-40:FF):
; offset, segment, then a check word, (offset + segment) xor 0A55Ah. Each
; ROM using this convention needs its own slot: 0F0h or 0F6h.
%ifndef INT19_SLOT
%define INT19_SLOT 0F0h
%endif

; INT 13h drive number for the CD (2048-byte sectors).
%ifndef CD_DRIVE
%define CD_DRIVE 0E0h
%endif

; Boot menu name, shown by BBS/PnP BIOSes.
%ifndef PRODUCT_NAME
%define PRODUCT_NAME 'CD-ROM (MKE CR-56x)'
%endif
