# MKECD: boot from a Panasonic/MKE CD-ROM drive

MKECD is an ISA option ROM that boots CDs from a **Panasonic/MKE (Matsushita
Kotobuki) CD-ROM drive on a Creative sound card's CD interface**. That's the
proprietary "Panasonic" connector found on Sound Blaster Pro and early
Sound Blaster 16 cards (e.g. the CT2770) and on some standalone MKE
interface cards. No PC BIOS can boot from these drives. With MKECD in a
spare boot-ROM socket (a network card's, typically) they boot like an ATAPI
drive would. After boot, DOS gets a drive letter for the CD without any
vendor driver.

![FreeDOS installer booting from the CD in 86Box](docs/img/mkecd-freedos-boot-86box.png)

## Features

* **El Torito floppy emulation**: 1.2, 1.44 and 2.88 MB images. Covers DOS
  and Windows 9x boot CDs.
* **El Torito no emulation**: isolinux, NT-style and most later boot CDs.
  The CD appears as INT 13h drive **E0h** with the extended-read functions
  (41h/42h/48h) and El Torito 4B00h/4B01h.
* **Driver swap**: when a floppy-emulation CD's image carries an ATAPI CD
  driver (`OAKCDROM.SYS`, `ATAPI_CD.SYS`, `VIDE-CDD.SYS`, `SSCDROM.SYS`,
  `CDROM.SYS`), the ROM hands DOS its own `MKECD.SYS` instead. So a plain
  Win98 boot CD gets a working CD drive letter with MSCDEX, unmodified.
  Hold **Shift** at boot to keep the CD's own driver.
* Works under **BBS/PnP BIOSes** (it shows up as a boot menu entry, via a PnP
  expansion header with a BEV) and under **older BIOSes** (it hooks INT 19h
  and offers the CD first, with **S** to skip).
* `MKECD.SYS` also works as a standalone DOS driver once the ROM is present.
* Small: about 5.2 KB, so it fits a 6 or 8 KB ROM (and can share a 16 KB
  window with another ROM, such as
  [diskserv-nbd](https://github.com/jonty-comp/diskserv-nbd)); 16 KB by
  default.
* A **probe ROM** for bring-up: it finds the drive and dumps what it reads,
  without hooking anything.

Not supported: El Torito hard-disk emulation, and the other MKE drive
families (CR-52x, CD200). The drive code reads the drive's version string
and only accepts the CR-562/CR-563 ("CR-56x") command set.

## Requirements

* A 386 or later (the code uses 32-bit registers).
* A Panasonic CR-562/CR-563 drive on a Creative-style ("SoundBlaster",
  `sbpcd` type 1) CD interface. The ROM probes I/O bases 230h, 250h, 260h and
  270h (Creative cards put the CD port at the SB base + 10h) and drive ids 0–3.
* A place for the ROM in C800–DFFF: a network card's boot-ROM socket, an EPROM
  board, or a [One ROM](https://onerom.org). Keep it clear of the video BIOS
  and other option ROMs.
* 4 KB of conventional memory while a CD-booted system runs (taken from the
  top of base memory, as BIOS-level drivers usually do).

## Building

Needs `nasm` and `python3`.

```bash
./build.sh
```

| Output | Use |
|---|---|
| `out/mkecd.bin` | **the boot ROM**, `ROM_SIZE_KB` long: for an EPROM or an emulator |
| `out/mkecd-64k.bin` | the same repeated to 64 KB, for a 27C512 / One ROM type 27512 |
| `out/mkecd-debug.bin`, `-debug-64k.bin` | boot ROM with on-screen debug markers |
| `out/MKECD.SYS` | the DOS CD driver (also built into the ROM) |
| `out/mkecd-probe.bin`, `-probe-64k.bin` | diagnostic probe ROM |
| `out/test-floppyemu.iso` | test CD: floppy emulation, checks the sector mapping |
| `out/test-noemu.iso` | test CD: no emulation, checks the INT 13h extensions |
| `out/*.lst` | listings |

### Customising

Build settings are in [`src/config.inc`](src/config.inc). Override any of
them without editing it:

```bash
NASMFLAGS="-DPOST_PORT=84h -DROM_SIZE_KB=8" ./build.sh
```

| Setting | Default | Meaning |
|---|---|---|
| `ROM_SIZE_KB` | 16 | ROM size in KB, any multiple of 2 (6 is enough) |
| `POST_PORT` | 80h | port for POST progress codes (some vendors use another, e.g. 84h); 0 = none |
| `CD_PORTS` | `230h, 250h, 260h, 270h` | CD interface bases to probe, in order |
| `BOOT_WAIT_10MS` | 200 | older-BIOS path: how long the boot prompt waits (10 ms units) |
| `CD_DRIVE` | 0E0h | INT 13h drive number of the CD |
| `INT19_SLOT` | 0F0h | older-BIOS path: where the replaced INT 19h vector is saved, as 6 bytes at 40:`INT19_SLOT` (offset, segment, check word = (offset + segment) xor A55Ah). Other ROMs following the same convention take 0F6h |
| `PRODUCT_NAME` | `'CD-ROM (MKE CR-56x)'` | boot menu name under a BBS/PnP BIOS |

## Installing

Program `out/mkecd.bin` (or `out/mkecd-64k.bin` for a 64 KB part) into an
EPROM for your boot-ROM socket, and enable the socket at a free address.

* **RTL8019AS network cards** (NE2000 clones): the boot ROM is configured in
  the card's EEPROM with Realtek's `RSET8019.EXE`. Jumperless mode, Boot ROM
  16 KB at e.g. D000h. Many cards ship with it already enabled. In 16 KB
  mode the chip holds the upper address lines high, so use the `-64k.bin`
  image on a 27C512 or One ROM.
* **One ROM**: flash `out/mkecd-64k.bin` as a 27512 image.
* **Sharing the socket**: BIOSes find option ROMs every 2 KB, so a 6 KB
  build (`NASMFLAGS="-DROM_SIZE_KB=6" ./build.sh`) leaves 10 KB of a 16 KB
  window for another ROM. For example
  [diskserv-nbd](https://github.com/jonty-comp/diskserv-nbd), a network
  disk server for the same card, whose `tools/combine.py` puts the two
  together. Both hook INT 19h in turn under older BIOSes, each with its
  own save slot.

## Using it

* **Older BIOS**: POST shows `MKECD 1.0: CR-56x at 0230h id 0, CD boot on (S
  skips)`. At boot the ROM says `MKECD: booting from CD-ROM...` and waits
  2 s: **S** continues the normal boot; otherwise it boots the CD, and
  continues the normal boot if there's no bootable disc. "Normal boot" is
  whatever INT 19h handler was there before MKECD: another option ROM's
  boot hook, or the BIOS.
* **BBS/PnP BIOS**: nothing is printed at POST. Pick **CD-ROM (MKE CR-56x)**
  from the BIOS's boot menu or boot order.
* **Driver swap**: on a floppy-emulation CD with a known ATAPI driver, the
  ROM prints `MKECD: OAKCDROM.SYS will load MKECD.SYS (hold Shift at boot to
  keep it)`. Then `MKECD.SYS 1.0: CD-ROM (MKE, via option ROM) as MSCD001`
  appears when CONFIG.SYS loads it, and MSCDEX assigns a drive letter.
* **Your own boot disks**: use `MKECD.SYS` like any CD driver,
  `DEVICE=MKECD.SYS /D:MSCD001` + `MSCDEX /D:MSCD001`. It needs the ROM: it
  refuses to load if the ROM hasn't booted the CD or isn't there.

Windows 98's boot CD loads several SCSI drivers after the CD driver. Their
ISA port probes can take a long time (they poke the sound card's ports too),
which looks like a pause after the `MKECD.SYS` line. That's those drivers,
not MKECD; skipping them in the boot menu's step-by-step mode avoids it.

## How it works

Details are in [docs/design.md](docs/design.md); in short:

* **Init**: finds the drive (status, `82h` read error, `83h` version). With a
  BBS/PnP BIOS (ES:DI → `$PnP`) it stays silent and the BIOS lists the BEV.
  Otherwise it hooks INT 19h and prints one line. It saves the vector it
  replaces in the BIOS data area (see `INT19_SLOT`) and chains to it when the
  CD isn't booted. So other option ROMs that hook INT 19h, before or after
  MKECD, still get their turn. If that saved copy has been overwritten, it
  falls back to the BIOS's own INT 19h, via the standard vector table at
  F000:FEF3.
* **Boot**: readies the drive (clears the media-change state, spins up, sets
  2048-byte frames), reads the El Torito boot record (LBA 17) and catalog,
  and checks the validation entry. Then it takes 4 KB at the top of base
  memory (state + a one-frame cache), hooks INT 13h through a small
  trampoline there, and:
  - floppy emulation: adds a floppy to the equipment word, loads the image's
    boot sector to 0000:7C00 and jumps there with DL = 00. Drive 00 is the
    CD image, read-only; drive 01 is the real A:, if there is one; other
    drives pass through.
  - no emulation: loads the image's sector count (512-byte units) to its
    load segment and jumps there with DL = E0h.
* **INT 13h drive E0h** (2048-byte sectors), for loaders and `MKECD.SYS`:

  | AH | Function |
  |---|---|
  | 41h | extensions present: BX = AA55h, AH = 21h, CX = 1, **DX = 'MK'** (identifies MKECD) |
  | 42h | extended read, any count |
  | 48h | drive parameters: size from the ISO 9660 volume descriptor, 2048 bytes/sector |
  | 10h | ready? |
  | 16h | disc changed? (also set after a drive "check" error) |
  | 4Bh | AL = 00/01 El Torito terminate/status (also with DL = 7Fh) |
  | 00h, 01h | succeed |

* **Driver swap**: at boot it reads the floppy image's FAT12 root directory,
  finds the ATAPI driver, and maps its sectors by walking the FAT chain (up
  to 24 fragments). Reads of those sectors return `MKECD.SYS`, zero-padded
  to the original size. Anything unexpected (no driver, file too small, odd
  FAT) → the image is served unchanged.
* **Reads**: MSF read command (`10h`), up to 16 frames per command, polled
  PIO from base+0. Up to four tries, re-preparing the drive before the last
  two. Every wait is bounded, timed off the port 61h refresh toggle.

POST codes (on `POST_PORT`): C0 init, C1 drive found, CE no drive; D0 boot,
D1 drive ready, D2 boot record, D3 catalog, D4 boot image loaded, D5 jump,
DE failed.

## Debug build

`out/mkecd-debug.bin` is the same ROM, but it prints one character per event:

| Char | Meaning |
|---|---|
| `T` | a drive wait timed out. A few at POST and boot are normal: they're the empty drive ids |
| `E` | the drive reported an error (its "check" state, usually a disc change) |
| `R` | a CD read was retried |
| `P` | drive re-prepared (status, spin-up, 2048-byte mode) |
| `N` | drive not ready / no disc |
| `.` | one INT 13h drive E0h read |
| `a`–`p` | another E0h call: `a` + low nibble of AH, e.g. `b` = 41h, `a` = 10h, `g` = 16h, `i` = 48h, `l` = 4Bh |

A healthy run with `MKECD.SYS` shows only `b`, `g` and dots.

## Probe ROM

`out/mkecd-probe.bin` hooks nothing: it prints what it finds and returns to
the BIOS. Use it to bring up new hardware.

1. Probes the `CD_PORTS` bases. A status of FF means nothing is there;
   otherwise it tries drive ids 0–3.
2. Per id: `82h` read error (clears the state), then `83h` read version.
   It prints the raw bytes; `CR-56…` is a CR-56x.
3. CR-56x only: status `05h`, spin-up `02h` if not spinning (up to 16 s),
   mode select `09 00 00 08 00` (2048-byte frames), capacity `85h`. Then it
   reads LBA 16 (expects `01 CD001`), LBA 17 (El Torito boot record) and the
   boot catalog, and decodes the catalog (media type, load segment, sector
   count, image LBA).
4. Waits for a key, or 15 s (`-DWAIT_10MS=n`), then returns.

Put a bootable CD in the drive to see the whole sequence. Its POST codes:
C0 start, C1 probing a port, C2 drive found, C3 status, C4 spin-up, C5 mode
select, C6 capacity, C7 read LBA 16, C8 read LBA 17, C9 boot catalog, CE no
drive, CF done.

## Testing

### Test CDs

* `tools/mkiso.py` builds a minimal ISO 9660 + El Torito image. It takes a
  1.2/1.44/2.88 MB floppy image, a 512-byte boot sector (padded into a
  1.44 MB test image), or, with `--noemu`, a no-emulation loader. Extra
  files go in the root directory.
* `out/test-floppyemu.iso`: the boot sector (`test/bootsect.asm`) prints DL,
  then reads floppy LBA 1, 1439 and 2879 through INT 13h and prints the
  marker `mkiso.py` wrote in each, checking the CHS→CD mapping.
* `out/test-noemu.iso`: a 3 KB loader (`test/noemu.asm`, spanning two CD
  frames). It checks DL = E0h, that the whole image arrived, 4B01h, 41h/48h,
  a 10-frame 42h read and reading a file.
* `test/mkp4iso.sh <FreeDOS x86BOOT.img> <SHSUCDX.COM> <out.iso>`: the
  driver-swap test. A FreeDOS boot floppy with a fake `OAKCDROM.SYS` that
  complains if it ever runs, SHSUCDX as MSCDEX, and `CHKBIG.COM`, which
  checks every byte of a 300 KB pattern file on the CD. Needs mtools.
* `out/test-int19chain.bin` (`test/int19chain.asm`): a 2 KB option ROM that
  hooks INT 19h with the same convention (slot 0F6h), and prints a line when
  it's reached. Load it at an address before or after MKECD to check that
  each chains to the other.
* `test/mkisolinuxiso.sh <syslinux-4.07 dir> <floppy.img> <out.iso>`:
  isolinux → memdisk → a floppy image, no emulation. Use syslinux 4.x:
  memdisk under 5.x/6.x fails with "Booting kernel failed: Invalid argument"
  on older BIOSes (a known syslinux issue, unrelated to the CD).

### 86Box

86Box (v5.0 and later) emulates the Creative MKE interface and the CR-563, so
nearly everything can be tested without hardware.
[`emu/86box/86box.cfg`](emu/86box/86box.cfg) is a ready VM: an ISA 486 (AMI
BIOS), 4 MB, SB16, the MKE interface at 230h with a CR-563 on the floppy-emulation
test CD, and a *Generic ISA ROM Board* loading `out/mkecd.bin` at D0000h.
Change `cdrom_01_image_path` to try other CDs. `nvr/isa486.nvr` holds a
valid CMOS for that machine, so it doesn't stop at "press F1".

For headless runs, `tools/emu/run86.sh <vmdir> <outdir> 30 shot1 ...` starts
86Box on Qt's VNC platform and grabs PNG frames with `tools/emu/vncshot.py`.
It expects the 86Box AppImage extracted to `~/opt/86box/squashfs-root` and
the ROM set in `~/opt/86box/roms`.

### Tested

In 86Box (ISA 486, AMI BIOS, emulated CR-563):
* the floppy-emulation and no-emulation test CDs (all checks pass);
* FreeDOS 1.3 booting from 1.2 MB and 1.44 MB floppy images on CD;
* INT 19h chaining both ways with `out/test-int19chain.bin`: at D400h it
  runs first and chains into MKECD, which boots the CD; at C800h with an
  empty drive, MKECD gives up and chains to it, and it hands over to the
  BIOS;
* the driver-swap CD: swap, drive letter, `DIR`/`TYPE`, and the 300 KB
  pattern check, also with the driver file split into 22 fragments;
* isolinux 4.07 → memdisk → FreeDOS 1.3 installer
  ([screenshot](docs/img/mkecd-noemu-isolinux-86box.png)).

On real hardware (486, Creative CT2770 SB16, CR-563, ROM in an RTL8019AS
card's socket):
* older-BIOS path: the Windows 98 SE boot CD boots, and the driver swap gives
  it a CD drive letter under MS MSCDEX;
* BBS/PnP path (rombios-based BIOS): the drive is detected at POST and the
  boot menu entry is registered.

## Licence and credits

MIT; see [LICENSE](LICENSE).

The MKE protocol details come from the Linux `sbpcd` driver by Eberhard
Mönkeberg. MKECD is written from scratch and contains no `sbpcd` code.
Emulator testing relies on [86Box](https://86box.net)'s MKE interface and
CR-563 emulation.
