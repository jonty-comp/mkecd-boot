; MKECD - boot option ROM for a Panasonic/MKE CD-ROM drive (CR-56x) on a
; Creative sound card's CD interface. El Torito floppy emulation (phase 1),
; no emulation (phase 2), and the OAKCDROM.SYS swap (phase 4).
; Design: docs/design.md.
;
; Init (POST): find the drive and print one line.
;   - BIOS passed "$PnP" at ES:DI (a BBS/PnP BIOS): print nothing (its POST
;     screen is full-screen); it lists our BEV ("CD-ROM (MKE CR-56x)") in its
;     boot menu.
;   - otherwise (older BIOS): hook INT 19h, saving the vector it replaces
;     at 40:INT19_SLOT. At boot we try the CD unless S is pressed, and chain
;     to that saved vector (another ROM's hook, or the BIOS's INT 19h) if
;     the disc isn't bootable.
; Boot: read the El Torito boot record and catalog, take 4 KB from the top of
;   base memory for state + a 2 KB frame buffer, hook INT 13h, then
;   - floppy emulation: load the image's boot sector to 0000:7C00 and jump to
;     it with DL = 00;
;   - no emulation: load the image's sector count (512-byte units) to its load
;     segment (07C0h -> entered at 0000:7C00) and jump to it with DL = E0h.
; INT 13h: drive E0h = the CD (2048-byte sectors: 41h/42h/48h, 4B01h);
;   with floppy emulation drive 00 = the CD floppy image (read-only) and
;   drive 01 = the real drive A:; others pass through. AX=4B00h/4B01h El
;   Torito terminate/status, for DL = 00, 7Fh or E0h.
;
; POST codes (POST_PORT, config.inc): C0 init, C1 drive found, CE no drive,
;   D0 boot start, D1 drive ready, D2 boot record, D3 catalog, D4 boot sector,
;   D5 jumping to the boot sector, DE boot failed.
; SPDX-License-Identifier: MIT

cpu 386
bits 16
org 0

%include "config.inc"

ROM_BLOCKS  equ ROM_SIZE_KB*2
SCRATCH     equ 2000h           ; state segment used at POST only
BIOS_SEG    equ 0F000h
BIOS_VECTAB equ 0FEF3h          ; IBM-compatible table of INT 08h-1Fh offsets
INT19_CHECK equ 0A55Ah          ; check word: (offset + segment) xor this
CDDRV       equ CD_DRIVE        ; INT 13h drive number of the CD (2048-byte sectors)


; ---------------------------------------------------------------- header
    db 55h, 0AAh, ROM_BLOCKS
    jmp near init
    times 18h-($-$$) db 0
    dw 0                        ; 18h: no PCI data structure
    dw pnp_header               ; 1Ah: PnP expansion header
    db 'MKECD'
    align 16
pnp_header:
    db '$PnP'
    db 1                        ; structure revision
    db 2                        ; length in 16-byte units
    dw 0                        ; next header
    db 0
    db 0                        ; checksum (set by mkrom.py)
    dd 0                        ; device id
    dw str_maker                ; 0Eh manufacturer
    dw str_product              ; 10h product name (shown in the boot menu)
    db 01h, 80h, 00h            ; 12h device type: mass storage, other
    db 14h                      ; 15h indicators: IPL device, read cacheable
    dw 0                        ; 16h BCV (none)
    dw 0                        ; 18h disconnect vector
    dw bev_entry                ; 1Ah BEV
    dw 0                        ; 1Ch reserved
    dw 0                        ; 1Eh static resource info

str_maker:   db 'MKECD', 0
str_product: db PRODUCT_NAME, 0

%include "util.inc"
%include "mke.inc"

; ---------------------------------------------------------------- init
init:
    pushf
    pushad
    push ds
    push es
    cld
    POST 0C0h
    xor bp, bp                  ; BP = 1 if a PnP (BBS-aware) BIOS called us
    cmp dword [es:di], '$PnP'
    jne .not_pnp
    inc bp
.not_pnp:
    mov ax, SCRATCH
    mov ds, ax
    call mke_detect             ; POST code only (C1 found / CE none)
    jc .none
    POST 0C1h
    or bp, bp
    jnz .x                      ; PnP BIOS: silent. It may be drawing a full-screen
                                ; POST display, and it lists our BEV by name.
    ; older BIOS: take over INT 19h, saving the vector we replace (another
    ; option ROM's hook, or the BIOS's own) for the boot prompt to chain to
    xor ax, ax
    mov es, ax
    mov ax, [es:19h*4]
    mov dx, [es:19h*4+2]
    cmp ax, int19_entry         ; already ours (init run twice): keep the saved one
    jne .save19
    mov bx, cs
    cmp dx, bx
    je .hooked
.save19:
    mov [es:400h+INT19_SLOT], ax
    mov [es:400h+INT19_SLOT+2], dx
    add ax, dx
    xor ax, INT19_CHECK
    mov [es:400h+INT19_SLOT+4], ax
    mov word [es:19h*4], int19_entry
    mov [es:19h*4+2], cs
.hooked:
    call print_found
    PRINT ', CD boot on (S skips)', 13, 10
    jmp .x
.none:
    POST 0CEh
    or bp, bp
    jnz .x
    PRINT 'MKECD 1.0: no CD-ROM drive found', 13, 10
.x:
    pop es
    pop ds
    popad
    popf
    retf

print_found:
    %ifdef DEBUG
    PRINT 'MKECD 1.0 DEBUG: CR-56x at '
%else
    PRINT 'MKECD 1.0: CR-56x at '
%endif
    mov ax, [S_BASE]
    call hex16
    PRINT 'h id '
    mov al, [S_ID]
    add al, '0'
    jmp putc

; ---------------------------------------------------------------- boot entries
; stock-BIOS path: replaces INT 19h
int19_entry:
    sti
    cld
    PRINT 13, 10, 'MKECD: booting from CD-ROM (S skips, hold Shift for the CD', 39, 's own CD driver)...', 13, 10
    mov cx, BOOT_WAIT_10MS
    call wait_key_timed
    jc .go
    and al, 0DFh
    cmp al, 'S'
    je bios_int19
.go:
    call cd_boot                ; returns only on failure
; Continue the boot without us: chain to the INT 19h vector saved at init.
; If that slot doesn't check out (overwritten, e.g. by a DOS program before
; a software INT 19h), go to the BIOS's own INT 19h through the IBM vector
; table at F000:FEF3.
bios_int19:
    xor ax, ax
    mov ds, ax
    mov ax, [400h+INT19_SLOT]
    mov dx, [400h+INT19_SLOT+2]
    mov bx, ax
    add bx, dx
    xor bx, INT19_CHECK
    cmp bx, [400h+INT19_SLOT+4]
    jne .bios
    or dx, dx                   ; segment 0: not a real handler
    jz .bios
    cmp ax, int19_entry         ; never back to ourselves
    jne .chain
    mov bx, cs
    cmp dx, bx
    je .bios
.chain:
    push dx
    push ax
    retf
.bios:
    mov ax, BIOS_SEG
    mov es, ax
    push ax
    push word [es:BIOS_VECTAB + (19h-8)*2]
    retf

; new-BIOS path: Bootstrap Entry Vector
bev_entry:
    sti
    cld
    call cd_boot                ; returns only on failure
    int 18h                     ; BIOS tries the next boot device
    jmp $

; ---------------------------------------------------------------- CD boot
; Returns (with a message) only if the CD can't be booted.
cd_boot:
    POST 0D0h
    ; state block: 4 KB below the current top of base memory (only taken for
    ; good once everything below has worked)
    xor ax, ax
    mov es, ax
    mov ax, [es:413h]
    sub ax, S_SIZE_KB
    shl ax, 6
    mov ds, ax
    xor di, di                  ; clear the state area (not the buffer)
    mov es, ax
    xor ax, ax
    mov cx, S_BUF/2
    rep stosw
    mov dword [S_SIG], 'MKCD'
    mov dword [S_CACHED], 0FFFFFFFFh

    call mke_detect
    jc .no_drive
    call mke_prepare
    jc .no_disc
    POST 0D1h

    mov eax, 17                 ; El Torito boot record volume descriptor
    call mke_read_frame
    jc .read_err
    cmp dword [S_BUF+1], 'CD00'
    jne .not_bootable
    cmp dword [S_BUF+7], 'EL T'
    jne .not_bootable
    cmp dword [S_BUF+11], 'ORIT'
    jne .not_bootable
    POST 0D2h
    mov eax, [S_BUF+47h]        ; boot catalog
    call mke_read_frame
    jc .read_err
    cmp byte [S_BUF], 1         ; validation entry
    jne .bad_catalog
    cmp word [S_BUF+1Eh], 0AA55h
    jne .bad_catalog
    xor ax, ax                  ; the validation entry's 16 words sum to 0
    mov si, S_BUF
    mov cx, 16
.cs:
    add ax, [si]
    add si, 2
    loop .cs
    or ax, ax
    jnz .bad_catalog
    cmp byte [S_BUF+20h], 88h   ; default entry bootable?
    jne .not_bootable
    POST 0D3h
    mov al, [S_BUF+21h]
    and al, 0Fh
    mov [S_MEDIA], al
    mov eax, [S_BUF+28h]
    mov [S_IMGLBA], eax
    mov ax, [S_BUF+22h]
    or ax, ax
    jnz .seg
    mov ax, 07C0h
.seg:
    mov [S_LOADSEG], ax
    mov ax, [S_BUF+26h]
    mov [S_SECCNT], ax
    cmp byte [S_MEDIA], 0
    je .noemu
    mov byte [S_CYLS], 80
    mov byte [S_HEADS], 2
    mov al, [S_MEDIA]
    mov ah, 15
    cmp al, 1
    je .geo
    mov ah, 18
    cmp al, 2
    je .geo
    mov ah, 36
    cmp al, 3
    jne .unsupported
.geo:
    mov [S_SPT], ah
    mov al, ah
    xor ah, ah
    mov cl, 160                 ; 80 cylinders x 2 heads
    mul cl
    mov [S_TOTAL], ax

    ; boot sector -> load segment
    mov es, [S_LOADSEG]
    xor di, di
    xor ax, ax
    call emu_sector
    jc .read_err
    POST 0D4h
    mov es, [S_LOADSEG]
    cmp word [es:510], 0AA55h
    je .commit
    PRINT 'MKECD: warning, boot sector has no 55AA signature', 13, 10
.commit:
    call swap_setup
    ; count real floppies, add ours to the equipment word
    xor ax, ax
    mov es, ax
    mov ax, [es:410h]           ; equipment word
    xor bl, bl
    test al, 1
    jz .nofd
    mov bl, al
    shr bl, 6
    inc bl
.nofd:
    mov [S_REALFD], bl
    inc bl                      ; plus the emulated drive, at most 2
    cmp bl, 2
    jbe .fdc
    mov bl, 2
.fdc:
    dec bl
    shl bl, 6
    and al, 3Eh
    or al, bl
    or al, 1
    mov [es:410h], ax
    mov byte [S_ACTIVE], 1
.hook:                          ; take the memory, hook INT 13h
    xor ax, ax
    mov es, ax
    sub word [es:413h], S_SIZE_KB
    mov eax, [es:13h*4]
    mov [S_OLD13], eax
    mov byte [S_TRAMP+0], 68h   ; push imm16 RAMSEG
    mov [S_TRAMP+1], ds
    mov byte [S_TRAMP+3], 0EAh  ; jmp far int13_entry
    mov word [S_TRAMP+4], int13_entry
    mov [S_TRAMP+6], cs
    cli
    mov word [es:13h*4], S_TRAMP
    mov [es:13h*4+2], ds
    sti
    xor dx, dx                  ; DL = boot drive
    cmp byte [S_MEDIA], 0
    jne .fd_msg
    PRINT 'MKECD: booting from CD (no emulation)...', 13, 10
    mov dl, CDDRV
    jmp .jump
.fd_msg:
    PRINT 'MKECD: booting '
    call print_media
    PRINT ' floppy image from CD...', 13, 10
.jump:
    POST 0D5h
    ; jump to the boot image
    mov ax, [S_LOADSEG]
    cmp ax, 07C0h
    jne .farseg
    push dx                     ; 0000:7C00 like a normal floppy boot
    push word 7C00h
    jmp .go
.farseg:
    push ax
    push word 0
.go:
    xor ax, ax
    mov ds, ax
    mov es, ax
    retf

    ; no emulation: load S_SECCNT 512-byte sectors (0 -> 4) to the load segment
.noemu:
    mov byte [S_CYLS], 1        ; spec packet geometry bytes read 0
    mov byte [S_HEADS], 1
    mov cx, [S_SECCNT]
    or cx, cx
    jnz .ne_cnt
    mov cx, 4
    mov [S_SECCNT], cx
.ne_cnt:
    movzx eax, word [S_LOADSEG] ; must end below our state block
    shl eax, 4
    movzx ebx, cx
    shl ebx, 9
    add eax, ebx
    mov bx, ds
    movzx ebx, bx
    shl ebx, 4
    cmp eax, ebx
    ja .too_big
    cmp word [S_LOADSEG], 50h   ; and above the BIOS data area
    jb .too_big
    mov es, [S_LOADSEG]
    xor di, di
    xor ax, ax
.ne_load:
    call emu_sector             ; 512 bytes of the image, ES:DI advances
    jc .read_err
    inc ax
    loop .ne_load
    POST 0D4h
    jmp .hook

.too_big:
    PRINT 'MKECD: boot image too big', 13, 10
    jmp .fail
.no_drive:
    PRINT 'MKECD: no CD-ROM drive', 13, 10
    jmp .fail
.no_disc:
    PRINT 'MKECD: no disc in the drive (status '
    call hex8
    PRINT ')', 13, 10
    jmp .fail
.read_err:
    PRINT 'MKECD: CD read error', 13, 10
    jmp .fail
.not_bootable:
    PRINT 'MKECD: CD is not bootable', 13, 10
    jmp .fail
.bad_catalog:
    PRINT 'MKECD: bad El Torito boot catalog', 13, 10
    jmp .fail
.unsupported:
    PRINT 'MKECD: boot image type '
    mov al, [S_BUF+21h]
    call hex8
    PRINT ' not supported (floppy or no emulation only)', 13, 10
.fail:
    POST 0DEh
    ret

print_media:
    push ax
    mov al, [S_MEDIA]
    cmp al, 1
    jne .m2
    PRINT '1.2 MB'
    jmp .x
.m2:
    cmp al, 2
    jne .m3
    PRINT '1.44 MB'
    jmp .x
.m3:
    PRINT '2.88 MB'
.x:
    pop ax
    ret

; ---------------------------------------------------------------- emulated sector
; AX = image sector -> DS:SI = its 512 bytes in the frame cache. CF on read error.
emu_map:
    push eax
    movzx eax, ax
    mov si, ax
    and si, 3
    shl si, 9
    add si, S_BUF
    shr eax, 2
    add eax, [S_IMGLBA]
    cmp eax, [S_CACHED]
    je .ok
    call mke_read_frame
    jc .x
.ok:
    clc
.x:
    pop eax
    ret

; copy emulated floppy sector AX (0-based) to ES:DI (DS = state).
; ES:DI is normalised first; DI advances by 512. CF set on a read error.
; Sectors of a swapped driver file come from our MKECD.SYS instead.
emu_sector:
    push eax
    push bx
    push cx
    push si
    push ax
    mov ax, di                  ; normalise ES:DI so the copy can't wrap
    shr ax, 4
    mov cx, es
    add cx, ax
    mov es, cx
    and di, 0Fh
    pop ax
    call swap_lookup
    jc .swap
    call emu_map
    jc .x
    mov cx, 256
    rep movsw
    clc
    jmp .x
.swap:                          ; BX = sector index within the file
    push ds
    mov si, bx
    shl si, 9
    xor cx, cx
    cmp si, DRV_SIZE
    jae .zeros
    mov cx, DRV_SIZE
    sub cx, si
    cmp cx, 512
    jbe .part
    mov cx, 512
.part:
    push cx
    push cs
    pop ds
    add si, drv_bin
    rep movsb
    pop cx
.zeros:
    neg cx
    add cx, 512
    xor al, al
    rep stosb
    pop ds
    clc
.x:
    pop si
    pop cx
    pop bx
    pop eax
    ret

; AX = image sector. In the swapped file: CF set, BX = sector index in the file.
swap_lookup:
    push cx
    push si
    movzx cx, byte [S_NRUNS]
    jcxz .no
    mov si, S_RUNS
.l:
    mov bx, ax
    sub bx, [si]
    jb .next
    cmp bx, [si+2]
    jae .next
    add bx, [si+4]
    pop si
    pop cx
    stc
    ret
.next:
    add si, 6
    loop .l
.no:
    pop si
    pop cx
    clc
    ret

; Look in the image's FAT12 root directory for a known ATAPI CD driver
; (drv_names) and set up S_RUNS so its sectors read as MKECD.SYS. Any
; surprise leaves S_NRUNS = 0 (image served unchanged). Shift held = off.
swap_setup:
    pushad
    push es
    mov byte [S_NRUNS], 0
    xor ax, ax
    mov es, ax
    test byte [es:417h], 03h
    jnz .shift
    xor ax, ax                  ; boot sector: BPB
    call emu_map
    jc .x
    cmp word [si+0Bh], 512
    jne .x
    mov bl, [si+0Dh]
    or bl, bl
    jz .x
    mov [S_SPC], bl
    mov dx, [si+0Eh]            ; reserved sectors = FAT start
    mov [S_FATST], dx
    movzx ax, byte [si+10h]     ; FATs * sectors per FAT
    mul word [si+16h]
    add ax, [S_FATST]
    mov bp, ax                  ; BP = root directory start
    mov ax, [si+11h]            ; root entries -> sectors
    add ax, 15
    shr ax, 4
    jz .x
    mov cx, ax
    add ax, bp
    mov [S_DATAST], ax
.rs:
    mov ax, bp
    call emu_map
    jc .x
    mov dx, 16
.re:
    cmp byte [si], 0            ; end of directory
    je .x
    test byte [si+0Bh], 18h     ; skip directories and the volume label
    jnz .nx
    call match_driver_name
    jc .found
.nx:
    add si, 32
    dec dx
    jnz .re
    inc bp
    loop .rs
    jmp .x
.found:
    mov eax, [si+1Ch]
    cmp eax, DRV_SIZE           ; our driver must fit
    jb .x
    mov [S_FSIZE], eax
    PRINT 'MKECD: '
    mov cx, 11
    push si
.nm:
    lodsb
    cmp al, ' '
    je .nmsp
    call putc
.nmsp:
    cmp cx, 4
    jne .nmn
    mov al, '.'
    call putc
.nmn:
    loop .nm
    pop si
    PRINT ' will load MKECD.SYS (hold Shift at boot to keep it)', 13, 10
    call msg_pause
    mov di, [si+1Ah]            ; DI = cluster
    xor bx, bx                  ; BX = file sectors so far
    mov si, S_RUNS
.cl:
    cmp di, 2
    jb .bad
    cmp di, 0FF0h
    jae .bad
    mov ax, di
    sub ax, 2
    movzx cx, byte [S_SPC]
    mul cx
    add ax, [S_DATAST]          ; AX = first sector of the cluster, CX = sectors
    cmp byte [S_NRUNS], 0
    je .newrun
    mov dx, [si-6]
    add dx, [si-4]
    cmp dx, ax
    jne .newrun
    add [si-4], cx              ; continues the last run
    jmp .added
.newrun:
    cmp byte [S_NRUNS], S_MAXRUNS
    jae .bad
    mov [si], ax
    mov [si+2], cx
    mov [si+4], bx
    add si, 6
    inc byte [S_NRUNS]
.added:
    add bx, cx
    movzx eax, bx
    shl eax, 9
    cmp eax, [S_FSIZE]
    jae .x                      ; the whole file is covered
    call fat12_next
    jc .bad
    jmp .cl
.bad:
    mov byte [S_NRUNS], 0
    PRINT 'MKECD: unexpected file layout, driver left alone', 13, 10
    jmp .x
.shift:
    PRINT 'MKECD: Shift held, CD drivers on the image left alone', 13, 10
    call msg_pause
.x:
    pop es
    popad
    ret

; leave a message on screen for ~1.5 s (DOS boot menus clear the screen)
msg_pause:
    push cx
    mov cx, 150
.w:
    call delay10ms
    loop .w
    pop cx
    ret

; DI = FAT12 cluster -> DI = next cluster. CF on read error.
fat12_next:
    push ax
    push bx
    push cx
    mov bx, di
    shr bx, 1
    add bx, di                  ; byte offset = n * 3 / 2
    call fat_byte
    jc .x
    mov cl, al
    inc bx
    call fat_byte
    jc .x
    mov ch, al
    mov ax, cx
    test di, 1
    jz .even
    shr ax, 4
    jmp .s
.even:
    and ax, 0FFFh
.s:
    mov di, ax
    clc
.x:
    pop cx
    pop bx
    pop ax
    ret

; BX = byte offset in the first FAT -> AL. CF on read error.
fat_byte:
    push bx
    push si
    mov ax, bx
    shr ax, 9
    add ax, [S_FATST]
    call emu_map
    jc .x
    and bx, 511
    mov al, [si+bx]
    clc
.x:
    pop si
    pop bx
    ret

; DS:SI = directory entry. CF set if its name is in drv_names.
match_driver_name:
    push cx
    push di
    push es
    push cs
    pop es
    mov di, drv_names
.n:
    cmp byte [cs:di], 0
    je .no
    push si
    push di
    mov cx, 11
    repe cmpsb
    pop di
    pop si
    je .yes
    add di, 11
    jmp .n
.yes:
    stc
    jmp .x
.no:
    clc
.x:
    pop es
    pop di
    pop cx
    ret

drv_names:                      ; ATAPI CD drivers found on boot floppies
    db 'OAKCDROMSYS'
    db 'ATAPI_CDSYS'
    db 'VIDE-CDDSYS'
    db 'SSCDROM SYS'
    db 'CDROM   SYS'
    db 0

drv_bin:                        ; MKECD.SYS
    incbin "MKECD.SYS"
DRV_SIZE equ $ - drv_bin

; ---------------------------------------------------------------- INT 13h
; Entered from the trampoline: [sp] = state segment, then the IRET frame.
int13_entry:
    push bp
    mov bp, sp                  ; [bp+2] state seg, [bp+4] ip, [bp+6] cs, [bp+8] flags
    push ds
    mov ds, [bp+2]
    sti                         ; CD reads take a while: keep the clock running
    cld
    cmp dl, CDDRV
    je .cd
    cmp ah, 4Bh                 ; El Torito status for "any drive" (7Fh)
    jne .not_7f
    cmp dl, 7Fh
    je .eltorito
.not_7f:
    cmp byte [S_ACTIVE], 0
    je .pass
    cmp ah, 4Bh
    je .eltorito
    cmp dl, 0
    je .emu
    cmp dl, 1
    jne .pass
    cmp byte [S_REALFD], 0
    jne .remap
.pass:                          ; jump to the old handler, caller's stack frame
    push ax                     ; [bp-4]
    mov ax, [S_OLD13+2]
    mov [bp+2], ax
    mov ax, [S_OLD13]
    xchg ax, [bp]               ; [bp] = offset, AX = caller BP
    push ax                     ; [bp-6]
    pop bp
    pop ax
    pop ds
    retf

.remap:                         ; drive 01 -> the real drive 00
    mov [S_REMAP_AH], ah
    mov dl, 0
    pushf
    call far [S_OLD13]
    pushf
    cmp byte [S_REMAP_AH], 08h  ; AH=08 returns DL itself; others keep DL = 01
    je .remap_dl
    mov dl, 1
.remap_dl:
    popf
    jmp .done_nost

.eltorito:
    cmp al, 1
    ja .bad
    cmp dl, 7Fh
    je .et
    or dl, dl
    jnz .pass
.et:
    push es
    push di
    push cx
    mov es, [bp-2]              ; caller DS:SI = specification packet
    mov di, si
    mov byte [es:di+0], 13h
    mov cl, [S_MEDIA]
    mov [es:di+1], cl
    mov cl, [S_MEDIA]           ; drive number: 00 (floppy emulation) or E0h
    or cl, cl
    jz .et_cd
    xor cl, cl
    jmp .et_drv
.et_cd:
    mov cl, CDDRV
.et_drv:
    mov [es:di+2], cl
    mov byte [es:di+3], 0       ; controller index
    mov ecx, [S_IMGLBA]
    mov [es:di+4], ecx
    mov word [es:di+8], 0       ; device specification
    mov word [es:di+0Ah], 0     ; user buffer segment
    mov cx, [S_LOADSEG]
    mov [es:di+0Ch], cx
    mov cx, [S_SECCNT]
    mov [es:di+0Eh], cx
    mov cl, [S_CYLS]
    dec cl
    mov [es:di+10h], cl
    mov cl, [S_SPT]
    mov [es:di+11h], cl
    mov cl, [S_HEADS]
    dec cl
    mov [es:di+12h], cl
    pop cx
    pop di
    pop es
    cmp al, 0
    jne .et_ok
    mov byte [S_ACTIVE], 0      ; 4B00h: terminate emulation
.et_ok:
    xor ah, ah
    clc
    jmp .done

.emu:
    cmp ah, 00h
    je .ok
    cmp ah, 01h
    je .status
    cmp ah, 02h
    je .read
    cmp ah, 03h
    je .wprot
    cmp ah, 04h
    je .ok
    cmp ah, 05h
    je .wprot
    cmp ah, 08h
    je .params
    cmp ah, 15h
    je .type
    cmp ah, 16h
    je .ok
    cmp ah, 17h
    je .ok
    cmp ah, 18h
    je .ok
.bad:
    mov ah, 01h                 ; invalid function
    stc
    jmp .done
.ok:
    xor ah, ah
    clc
    jmp .done
.status:
    mov al, [S_LASTST]
    mov ah, al
    clc
    jmp .done_nost
.wprot:
    mov ah, 03h
    stc
    jmp .done
.type:
    mov ah, 02h                 ; floppy with change line
    clc
    jmp .done_nost
.params:
    push ds
    xor ax, ax
    mov ds, ax
    les di, [1Eh*4]             ; diskette parameter table
    mov dl, [410h]              ; floppy count from the equipment word
    pop ds
    shr dl, 6
    inc dl
    mov bl, [S_MEDIA]
    shl bl, 1                   ; 1->2 (1.2M), 2->4 (1.44M), 3->6 (2.88M)
    xor bh, bh
    mov ch, [S_CYLS]
    dec ch
    mov cl, [S_SPT]
    mov dh, [S_HEADS]
    dec dh
    xor ax, ax
    clc
    jmp .done

.read:                          ; AL count, CH/CL cyl+sector, DH head, ES:BX buffer
    or al, al
    jz .bad
    push bx
    push cx
    push dx
    push si
    push di
    push es
    mov di, bx                  ; ES:DI = caller buffer
    mov bl, cl
    and bx, 3Fh                 ; BX = sector (1-based)
    jz .rd_nf
    cmp bl, [S_SPT]
    ja .rd_nf
    cmp dh, [S_HEADS]
    jae .rd_nf
    mov si, ax                  ; SI = caller AX (AL = count)
    mov al, cl                  ; cylinder = CH + (CL bits 6-7) << 2
    xor ah, ah
    shl ax, 2
    and ax, 300h
    mov al, ch
    or ah, ah
    jnz .rd_nf
    cmp al, [S_CYLS]
    jae .rd_nf
    mul byte [S_HEADS]          ; AX = cyl * heads
    add al, dh
    adc ah, 0
    mov cx, ax
    mov al, [S_SPT]
    xor ah, ah
    mul cx                      ; AX = (cyl * heads + head) * spt
    add ax, bx
    dec ax                      ; AX = first sector (0-based)
    mov cx, si
    xor ch, ch                  ; CX = sectors to read
    xor bx, bx                  ; BX = sectors done
.rd_loop:
    cmp ax, [S_TOTAL]
    jae .rd_short
    call emu_sector             ; keeps AX; advances ES:DI
    jc .rd_ioerr
    inc ax
    inc bx
    loop .rd_loop
    mov al, bl
    xor ah, ah
    clc
    jmp .rd_exit
.rd_short:
    mov al, bl
    mov ah, 04h                 ; sector not found
    stc
    jmp .rd_exit
.rd_ioerr:
    mov al, bl
    mov ah, 20h                 ; controller failure
    stc
    jmp .rd_exit
.rd_nf:
    xor al, al
    mov ah, 04h
    stc
.rd_exit:
    pop es
    pop di
    pop si
    pop dx
    pop cx
    pop bx
    jmp .done

; ---- drive E0h: the CD itself, 2048-byte sectors (used by MKECD.SYS)
.cd:
%ifdef DEBUG
    push ax                     ; DEBUG: '.' per read, the function letter otherwise
    cmp ah, 42h
    mov al, '.'
    je .cd_dbg
    mov al, ah
    and al, 0Fh
    add al, 'a'
.cd_dbg:
    call putc
    pop ax
%endif
    cmp ah, 42h
    je .cd_read
    cmp ah, 41h
    je .cd_check_ext
    cmp ah, 48h
    je .cd_params
    cmp ah, 10h
    je .cd_ready
    cmp ah, 16h
    je .cd_changed
    cmp ah, 4Bh
    jne .cd_n4b
    cmp al, 1
    jbe .et
    jmp .cd_bad
.cd_n4b:
    cmp ah, 01h
    jbe .cd_ok
.cd_bad:
    mov ah, 01h
    stc
    jmp .done_nost
.cd_ok:
    xor ah, ah
    clc
    jmp .done_nost
.cd_check_ext:
    cmp bx, 55AAh
    jne .cd_bad
    mov bx, 0AA55h
    mov ah, 21h                 ; EDD 1.1
    mov cx, 1                   ; extended disk access functions
    mov dx, 'MK'                ; the MKECD ROM
    clc
    jmp .done_nost
.cd_read:                       ; caller DS:SI = disk address packet
    push eax
    push cx
    push di
    push es
    mov es, [bp-2]
    mov cx, [es:si+2]
    mov eax, [es:si+8]
    les di, [es:si+4]
    call mke_read_to
    pop es
    pop di
    pop cx
    pop eax
    mov ah, 0
    jnc .done_nost
    mov ah, 20h
    jmp .done_nost              ; CF still set
.cd_params:                     ; caller DS:SI = result buffer
    push eax
    push es
    mov es, [bp-2]
    call mke_check
    jc .cd_params_nr
    mov eax, 16                 ; volume size from the ISO 9660 primary descriptor
    call mke_read_frame
    jc .cd_params_nr
    mov eax, [S_BUF+80]
    cmp word [es:si], 1Ah
    jb .cd_params_small
    mov word [es:si], 1Ah
    mov word [es:si+2], 0014h   ; removable, change line
    mov dword [es:si+4], 0
    mov dword [es:si+8], 0
    mov dword [es:si+0Ch], 0
    mov [es:si+10h], eax
    mov dword [es:si+14h], 0
    mov word [es:si+18h], 2048
    pop es
    pop eax
    xor ah, ah
    clc
    jmp .done_nost
.cd_params_small:
    pop es
    pop eax
    jmp .cd_bad
.cd_params_nr:
    pop es
    pop eax
    mov ah, 0AAh                ; not ready
    stc
    jmp .done_nost
.cd_ready:
    call mke_check
    mov ah, 0
    jnc .done_nost
    mov ah, 0AAh
    jmp .done_nost
.cd_changed:
    call mke_check
    jc .cd_ch_yes
    test byte [S_CHANGED], 1
    jz .cd_ok
.cd_ch_yes:
    and byte [S_CHANGED], 0FEh
    mov ah, 06h                 ; media changed
    stc
    jmp .done_nost

.done:                          ; AH = status, CF = result (drive 00 status kept)
    mov [S_LASTST], ah
.done_nost:
    jc .err
    and byte [bp+8], 0FEh
    jmp .out
.err:
    or byte [bp+8], 1
.out:
    pop ds
    pop bp
    add sp, 2
    iret

; ---------------------------------------------------------------- pad; checksum byte set by mkrom.py
    times (ROM_BLOCKS*512)-1-($-$$) db 0FFh
    db 0
