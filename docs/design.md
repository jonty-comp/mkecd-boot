# MKECD — design notes

How the option ROM works and why, plus the plan for the next phase. For
building and using it, see the [README](../README.md).

Goal: boot from a CD in a Panasonic/MKE drive on a Creative sound card's CD
interface (the proprietary "Panasonic" connector on SB Pro/SB16-era cards).
PC BIOSes of the time only boot from floppy and hard disk; later ones add
ATAPI CD boot, but none of them can drive this interface. The option ROM
supplies the missing piece, from any boot-ROM socket (a network card's is the
usual choice) or ROM board.

| Phase | What | Status |
|---|---|---|
| 1 | El Torito floppy emulation | done |
| 2 | El Torito no emulation | done |
| 3 | El Torito hard-disk emulation | not planned |
| 4 | Swap `OAKCDROM.SYS` & co. for `MKECD.SYS` on the fly | done |
| 5 | Disk server over ATA-over-Ethernet | planned |

## 1. How it fits with the BIOS

* It's a standard ISA option ROM: a `55 AA` header, a length byte, an init
  entry at offset 3, and a checksum that sums to 0. BIOSes scan C800–DFFF in
  2 KB steps and far-call the init entry.
* **BBS/PnP BIOS** (BIOS Boot Specification; e.g. rombios/Bochs-derived
  BIOSes, most mid-90s and later BIOSes): the BIOS passes ES:DI → `$PnP` to
  the init entry, then reads the PnP expansion header at offset 1Ah. A
  **BEV** (Bootstrap Entry Vector, offset 1Ah within that header) becomes a
  boot device named by the header's product string (`PRODUCT_NAME`). So:
  - at init with `$PnP` at ES:DI, the ROM hooks nothing and prints nothing
    (the BIOS may be drawing a full-screen POST display);
  - when the BEV is picked, it detects the drive, boots the CD, and returns
    to the BIOS (INT 18h) if it can't.
  - No BCV (Boot Connection Vector): this isn't a hard disk.
* **Older BIOS** (no `$PnP` at ES:DI): the ROM hooks INT 19h. At boot it shows
  a prompt for `BOOT_WAIT_10MS` (S skips). If S is pressed, or the CD can't
  be booted, it chains to the INT 19h vector it replaced. That may be
  another option ROM's hook, so several boot ROMs can coexist. The ROM
  can't store anything in itself, so init saves that vector in the BIOS data
  area's inter-application bytes: 6 bytes at 40:`INT19_SLOT` (offset,
  segment, check word = (offset + segment) xor A55Ah). Each ROM using this
  convention takes its own slot: 40:F0 or 40:F6. If the check fails (a
  program overwrote the area before a software INT 19h), it falls back to
  the BIOS's own INT 19h, found through the IBM compatibility vector table
  at F000:FEF3.
* The system BIOS isn't patched, and its own El Torito code (ATAPI only),
  if any, is not used.

## 2. Drive protocol (from Linux `sbpcd.c`, 2.6.16)

All polled; no IRQ or DMA needed.

| Port | Read | Write |
|---|---|---|
| base+0 | info (result) bytes; **also data on Creative cards** | command bytes |
| base+1 | status | select info/data (Creative "SBPRO 1" only) |
| base+2 | data (non-Creative "type 0" cards only) | reset |
| base+3 | — | drive select / enable |

* Status bits at base+1 are **active low**: bit 2 = result ready, bit 1 = data
  ready, plus an "attention" bit used by CR-52x.
* Creative cards are `sbpcd` type 1: data comes from base+0 after
  `OUT base+1,1`; write `0` to go back to reading results. On type 1, drive
  select uses swapped bits: `sel = (id&1)<<1 | (id&2)>>1`.
* A command is 7 bytes (pad with zeros) written to base+0; results are read
  from base+0 while result-ready is low.
* **Drive identification:** send `0x82` (read error, 9 bytes, just to clear the
  error), then `0x83` (read version, 12 bytes):
  - `"MATSHITA"` → CR-521/522/523 (fam0, 1x)
  - `"CR-56"` → CR-562/563 (fam1, 2x)
  - otherwise try the CD200 command set (`0x03`/`0x12`); Teac and Longshine
    are out of scope.
* Commands we need:

| | fam0 (CR-52x) | fam1 (CR-56x) |
|---|---|---|
| status | `81` | `05` |
| reset | `OUT base+2,0`, then wait 5 s | `0A`, then wait 1 s |
| spin up | `05` | `02` |
| set mode (2048-byte frames) | `84 00 08 00 00` | `09 00 00 08 00` |
| capacity | `88` → 3-byte LBA | `85` → MSF |
| read frames | `02 lba/msf ×3, count hi, lo, flag` (flag 0 = LBA on older firmware, 2 = BCD MSF on firmware ≥ 2.01) | `10 M S F 00 count hi, lo` (binary MSF) |

* Data transfer: per 2048-byte frame, wait for data-ready, select data, then
  `rep insb` 2048 bytes from base+0 (8-bit; the SB16 has no 16-bit CD data
  path).
* Errors: a "check" bit in the status byte → `0x82` read error to clear it.
  `sbpcd` retries 6 times.
* Timeouts: `sbpcd` allows up to 16 s for status during spin-up and about 5 s
  per frame. Every wait in the ROM is bounded, timed off the port 61h refresh
  toggle (with a poll-count cap in case a chipset doesn't toggle it).


The ROM's drive code is written from scratch from these protocol facts; no
`sbpcd` code is used.

## 3. El Torito

1. Read sector 17 (Boot Record Volume Descriptor), check `CD001` and
   `EL TORITO SPECIFICATION`, and get the boot catalog LBA.
2. Read the catalog: validation entry (checksum, `55 AA`), then the default
   entry: media type, load segment, sector count, image LBA.
3. By media type:
   - **1.2/1.44/2.88 MB floppy emulation** (phase 1): the CD image becomes
     drive 00h and the real floppy moves to 01h. Hook INT 13h:
     - DL=00 → serve AH=00/01/02/04/08/15/16 from the CD (512-byte sector
       → 2048-byte frame + offset, with a one-frame cache);
     - DL=01 → pass to the old handler as DL=00;
     - add AX=4B01h/4B00h (emulation status / terminate).
     Then load sector 0 to 0000:7C00, DL=00, and jump.
   - **Hard disk emulation:** same idea as drive 80h, shifting the real disks
     up. Rare; phase 3 only if wanted.
   - **No emulation** (phase 2): load *n* 512-byte virtual sectors to the load
     segment, DL = CD drive number (E0h), and provide INT 13h extensions for
     it (41h, 42h, 48h, 4B01h). Needed for isolinux and NT-style CDs.
4. RAM: take 2–4 KB from the top of conventional memory (40:13 − 4) for the
   frame buffer and state, as BIOS-level drivers usually do.


**What's worth booting on a 386/486:** DOS/Win9x boot CDs use floppy
emulation (phase 1). isolinux, NT-family and most later CDs use no emulation
(phase 2).

**Booting vs reading the CD afterwards.** Phase 1 gets a boot CD *booted*.
Whether the booted DOS can then *read* the CD depends on the CD driver in the
boot image. A plain Win98 boot CD loads `OAKCDROM.SYS`, which only knows ATAPI
hardware, finds no drive, and leaves MSCDEX with nothing to attach to. Phase 4
fixes that.

## 4. Phase 4: swap `OAKCDROM.SYS` on the fly

Goal: a plain, unmodified Win98 (or similar) boot CD gets a working CD drive
letter after boot. Nothing on the CD changes.

**Idea.** The ROM serves every sector of the emulated floppy, so it can change
one file as DOS reads it:
1. When floppy emulation starts, read the image's boot sector (BPB) and FAT12
   root directory and look for `OAKCDROM.SYS`. On the Win98 boot floppy it
   is in the root, about 41 KB. Record its start cluster and size, and walk its
   FAT chain to get the list of image sectors that make up the file.
2. In the INT 13h read handler: when a sector in that list is read, return the
   matching 512 bytes of **our own CD driver** (kept in the ROM), padded with
   zeros to the file's size, instead of the image's bytes. Every other sector
   is served unchanged.
3. Our driver takes its device name from `/D:` like the original, so
   `CONFIG.SYS` (`DEVICE=OAKCDROM.SYS /D:MSCD001`) and `AUTOEXEC.BAT`
   (`MSCDEX /D:MSCD001`) work unedited. It ignores the command-line options
   it doesn't need.

**The driver (`MKECD.SYS`, also built as a standalone file).** A DOS
character-device CD driver with the MSCDEX extensions. What MSCDEX needs:
- INIT (00h): find the ROM (INT 13h 41h on drive E0h answers with DX='MK')
  and fail cleanly if it's missing.
- IOCTL input (03h): device status, sector size (2048), volume size, media
  changed, return device header address. Also location of head and drive
  bytes if MSCDEX asks for them.
- READ LONG (80h): cooked 2048-byte sectors, HSG/LBA addressing (Red Book/MSF
  addressing optional).
- SEEK (83h) and device open/close: accept and do nothing.
- Everything else (audio play etc.): return "unknown command".

Each request goes through the ROM's INT 13h extensions on drive E0h. The
driver is tiny because the drive code is all in the ROM.

**Fail-safe rules.**
- No `OAKCDROM.SYS` in the root, an unexpected FAT layout, or a file too small
  for our driver → serve the image unchanged (behaves as phase 1).
- The swap is only made when floppy emulation is active from our ROM. It's
  never made on real floppies or hard disks.
- A key at the CD boot prompt (e.g. hold **Shift**) turns the swap off, for
  debugging and for CDs whose `OAKCDROM.SYS` should be left alone.

**Notes.**
- Other boot CDs use other ATAPI driver names. `ATAPI_CD.SYS`,
  `VIDE-CDD.SYS`, `CDROM.SYS` and `SSCDROM.SYS` are also matched; the list is
  a small table (`drv_names` in `src/mkecd.asm`).
- Win98 setup's later Windows-mode phase may want the CD again after the
  first reboot, through a protected-mode driver this ROM can't provide.
  Copying `WIN98\` to the hard disk and running setup from there is the
  dependable way.
- Some boot images are compressed or are not FAT12 (e.g. some
  multi-boot menus): the fail-safe covers these.


## 5. Phase 5 (planned): disk server over ATA-over-Ethernet

Goal: pick "disk server" from the boot menu (or press a key at the INT 19h
prompt). Instead of booting an OS, the machine serves its IDE disk(s) on the
LAN as block devices, and another machine mounts the partitions and reads or
writes them. Like a Mac's "target disk mode": good for copying data off old
disks and for backups.

**Why AoE and not TCP/IP.** AoE (Coraid, spec r11) uses raw Ethernet frames
(EtherType `88A2h`): no ARP, IP or TCP, just request/response frames. Linux
has an initiator in mainline (`modprobe aoe`, plus `aoetools`); the disk
appears as `/dev/etherd/e<shelf>.<slot>`, with partitions as `…p1`, `…p2`.
A TCP/IP stack with NBD on top would be several times bigger.


**Entering the mode.**
- BBS/PnP BIOS: a second `$PnP` header, chained through the first header's
  "next header" word (+06h), with its own product name and BEV, so it shows
  up as a second boot menu entry ("Network disk server (AoE)").
- Older BIOS: a key at the INT 19h prompt (e.g. **N**).
- It never runs alongside an OS: the machine is dedicated to serving until
  power-off or Ctrl-Alt-Del. Nothing else writes the disks meanwhile, so the
  remote side can safely mount read-write.

**Parts.**
- **NE2000 driver (RTL8019AS)**, polled, no IRQ: reset, read MAC from PROM,
  init ring (the chip's 16 KB SRAM), send frame, receive frame (remote DMA
  PIO, 16-bit). The I/O base comes from probing the usual NE2000 bases, or
  from the RTL8019AS CONFIG registers (when the ROM lives on that card).
- **AoE target**: answers to our shelf/slot or the broadcast `FFFF.FF`.
  - Query Config (cmd 1): reply with buffer count, sector count and config
    string.
  - ATA (cmd 0): IDENTIFY DEVICE (`ECh`, built from the drive's own
    IDENTIFY), READ/WRITE SECTORS and their EXT forms (`20h/30h`,
    `24h/34h`; LBA28 is enough for these disks). At most 2 sectors per frame
    at 1500 MTU. Echo the tag; set the response flag and the error field.
  - Advertise a buffer count of 1–2 so the initiator doesn't flood the
    polled NIC.
- **Direct IDE PIO driver** (primary channel 1F0h, master and slave):
  IDENTIFY, READ/WRITE SECTORS, all LBA28. This doesn't use the BIOS's disk
  calls, so it works the same whether or not the BIOS has INT 13h
  extensions, and it exports the raw disk with no BIOS geometry translation.
  One AoE slot per drive (e.g. shelf 0, slots 0/1).
- **Status screen**: MAC address, exported disks and sizes, read/write
  counters, last error. A "read-only" toggle at entry (default **read-only**
  for safety; a key switches to read-write).


**Using it from Linux** (a real Linux box, a Pi, or a VM with *bridged*
networking: a NAT'd VM network won't pass raw Ethernet frames):
```
modprobe aoe
aoe-discover; aoe-stat
mount /dev/etherd/e0.0p1 /mnt        # normal partitions
```
For a disk with a drive overlay (e.g. Ontrack Disk Manager), the real
partition table sits after the overlay's own sectors (often 63). Map it with
an offset and let Linux find the partitions:
```
losetup -P -o $((63*512)) /dev/loop0 /dev/etherd/e0.0
mount /dev/loop0p1 /mnt
```
(Check the exact offset first by looking for the `55 AA` partition sector.)

**Limits.**
- **Speed**: 10 Mbit, ISA, polled PIO, two sectors per frame → about
  0.5–1 MB/s. Fine for copying data off; a 500 MB disk takes about
  10–15 min.
- **No security**: anyone on the same Ethernet segment can read and write the
  exported disks. Layer-2 frames aren't routed, so exposure stays local.
  Default to read-only; use read-write only on a trusted LAN.
- **No Windows client built in** (third-party WinAoE existed); the target is
  Linux.


**Test plan.** First QEMU: it has an `ne2k_isa` NIC and IDE, and the host can
run the `aoe` initiator on a tap/bridge interface. That covers most of the
work before real hardware. Then the real machine read-only: compare a
`dd` image against a known file. Then read-write on a scratch partition.


## 6. Size

The boot ROM (phases 1, 2 and 4, including the built-in `MKECD.SYS`) is about
5.2 KB, so it fits an 8 KB ROM (`ROM_SIZE_KB=8`). Phase 5 is estimated at
another 2.5 KB (NE2000 driver 0.7 KB, AoE target 1.0 KB, IDE driver and
status screen 0.8 KB). The probe ROM is 2.7 KB.

## 7. Hosting the ROM

* Any socket or board that maps a ROM into C800–DFFF works. Network cards'
  boot-ROM sockets are the obvious place. Make sure the window doesn't
  overlap the video BIOS (C000–C7FF) or other ROMs.
* **RTL8019AS (NE2000-compatible) cards:** in jumperless mode the boot ROM is
  set in the 93C46 EEPROM, with Realtek's `RSET8019.EXE`. Its smallest window
  is **16 KB**. In 16 KB mode the chip drives BA14/BA15 high, so a 64 KB ROM
  only shows its top 16 KB: the build's `-64k.bin` image (the ROM repeated to
  64 KB) works whatever the chip and address lines. Many cards ship with the
  boot ROM already enabled at a sensible address.
* A [One ROM](https://onerom.org) can emulate a 27C512 in a 28-pin socket and
  be reflashed over USB.
