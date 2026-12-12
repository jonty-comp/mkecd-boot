; mke.inc - Panasonic/MKE CD-ROM driver for a Creative (sbpcd "type 1")
; interface. Protocol facts from Linux drivers/cdrom/sbpcd.c; only the
; CR-56x command set (fam1) is used for reads.
;
; Every routine expects DS = the state segment (layout below) and keeps all
; registers it doesn't return, except where noted. Every wait is bounded.
;
; Ports: base+0 cmd out / info+data in, base+1 status in / select info-data out,
;        base+2 reset, base+3 drive select. Status bits are active LOW:
;        bit2 = result ready, bit1 = data ready. An idle interface reads FF.
; SPDX-License-Identifier: MIT

; ---- state segment layout (shared with the INT 13h emulation) ----
S_TRAMP     equ 000h            ; INT 13h trampoline (push RAMSEG / jmp far)
S_SIG       equ 010h            ; 'MKCD'
S_BASE      equ 014h            ; word: port base
S_ID        equ 016h            ; byte: drive id 0-3
S_FAM       equ 017h            ; byte: 1 = CR-56x
S_OLD13     equ 018h            ; dword: previous INT 13h
S_IMGLBA    equ 01Ch            ; dword: boot image CD LBA
S_CACHED    equ 020h            ; dword: CD LBA held in S_BUF (FFFFFFFF = none)
S_MEDIA     equ 024h            ; byte: El Torito media type (1/2/3)
S_ACTIVE    equ 025h            ; byte: floppy emulation on
S_LASTST    equ 026h            ; byte: last INT 13h status for drive 0
S_SPT       equ 027h            ; byte: sectors per track
S_CYLS      equ 028h            ; byte: cylinders
S_HEADS     equ 029h            ; byte: heads
S_STAT      equ 02Ah            ; byte: last drive status byte
S_REALFD    equ 02Bh            ; byte: real floppy drives before emulation
S_LOADSEG   equ 02Ch            ; word: El Torito load segment
S_SECCNT    equ 02Eh            ; word: El Torito sector count
S_TOTAL     equ 030h            ; word: emulated sectors (cyls*heads*spt)
S_REMAP_AH  equ 032h            ; byte: AH of a call remapped to the real A:
S_CHANGED   equ 033h            ; byte: bit0 = disc may have changed (cleared by INT 13h E0h/16h),
                                ;       bit1 = drive needs spin-up + mode select again
S_RDLBA     equ 034h            ; dword: mke_read_to: next LBA
S_RDLEFT    equ 038h            ; word: mke_read_to: frames left
S_RDTRY     equ 03Ah            ; byte: mke_read_to: tries left
S_NRUNS     equ 03Bh            ; byte: driver swap: runs in S_RUNS (0 = no swap)
S_FSIZE     equ 03Ch            ; dword: driver swap: size of the file being replaced
S_RESP      equ 040h            ; 32 bytes: drive result bytes
S_CMD       equ 060h            ; 7 bytes: command
S_FATST     equ 068h            ; word: image FAT start sector
S_DATAST    equ 06Ah            ; word: image data area start sector
S_SPC       equ 06Ch            ; byte: image sectors per cluster
S_RUNS      equ 070h            ; driver swap runs: (image sector, count, file sector) words
S_MAXRUNS   equ 24              ; 24 * 6 = 90h bytes, up to 0100h
S_BUF       equ 100h            ; 2048 bytes: frame buffer
S_SIZE_KB   equ 4               ; block taken from the top of base memory

ST_RESULT   equ 04h
ST_DATA     equ 02h

; drive select: Creative cards swap the two id bits
mke_select:
    push ax
    push dx
    mov al, [S_ID]
    mov ah, al
    and al, 1
    shl al, 1
    shr ah, 1
    and ah, 1
    or al, ah
    mov dx, [S_BASE]
    add dx, 3
    out dx, al
    sub dx, 2
    xor al, al                  ; base+1 <- 0: read info, not data
    out dx, al
    pop dx
    pop ax
    ret

; drain pending result bytes (at most 64)
mke_flush:
    push ax
    push cx
    push dx
    mov cx, 64
    mov dx, [S_BASE]
.f:
    inc dx
    in al, dx
    dec dx
    test al, ST_RESULT
    jnz .x
    in al, dx
    loop .f
.x:
    pop dx
    pop cx
    pop ax
    ret

mke_cmd_clear:
    push ax
    push cx
    push si
    mov si, S_CMD
    mov cx, 7
.c:
    mov byte [si], 0
    inc si
    loop .c
    pop si
    pop cx
    pop ax
    ret

; send AL followed by six zero bytes
mke_cmd_simple:
    call mke_cmd_clear
    mov [S_CMD], al
; send the 7 bytes at S_CMD
mke_cmd_send:
    push ax
    push cx
    push dx
    push si
    call mke_flush
    mov dx, [S_BASE]
    mov si, S_CMD
    mov cx, 7
.s:
    mov al, [si]
    out dx, al
    inc si
    loop .s
    pop si
    pop dx
    pop cx
    pop ax
    ret

; wait until any status bit in AH goes low. BP = timeout in ms.
; returns AL = status, CF set on timeout.
mke_wait:
    push bx
    push cx
    push dx
    push si
    push bp
    mov dx, [S_BASE]
    inc dx
    mov si, bp
    or si, si
    jnz .ms
    inc si
.ms:
    mov bp, 67                  ; ~67 refresh edges of 15 us = 1 ms
.edge:
    in al, 61h
    and al, 10h
    mov bh, al
    mov bl, 0                   ; poll cap per edge (256 polls)
.poll:
    in al, dx
    mov cl, al
    and al, ah
    cmp al, ah
    jne .ready
    in al, 61h
    and al, 10h
    cmp al, bh
    jne .next_edge
    dec bl
    jnz .poll
.next_edge:
    dec bp
    jnz .edge
    dec si
    jnz .ms
    DBG 'T'                     ; DEBUG: a wait timed out
    in al, dx
    pop bp
    pop si
    pop dx
    pop cx
    pop bx
    stc
    ret
.ready:
    mov al, cl
    pop bp
    pop si
    pop dx
    pop cx
    pop bx
    clc
    ret

; read up to CX result bytes into S_RESP, BP = timeout (ms) per byte.
; returns AX = bytes read.
mke_read_resp:
    push bx
    push cx
    push dx
    push di
    mov di, S_RESP
    xor bx, bx
.r:
    mov ah, ST_RESULT
    call mke_wait
    jc .x
    mov dx, [S_BASE]
    in al, dx
    mov [di], al
    inc di
    inc bx
    loop .r
.x:
    mov ax, bx
    pop di
    pop dx
    pop cx
    pop bx
    ret

; one status byte into S_STAT (BP = timeout ms). CF set on timeout.
mke_get_status:
    push ax
    push cx
    mov cx, 1
    call mke_read_resp
    or ax, ax
    jz .to
    mov al, [S_RESP]
    mov [S_STAT], al
    pop cx
    pop ax
    clc
    ret
.to:
    mov byte [S_STAT], 0
    pop cx
    pop ax
    stc
    ret

; read error (82h -> 8 bytes + status), clears the drive's check state
mke_read_error:
    DBG 'E'                     ; DEBUG: drive reported an error (check state)
    mov byte [S_CHANGED], 3     ; the "check" state is usually a media change
    push ax
    push cx
    push bp
    mov al, 82h
    call mke_cmd_simple
    mov cx, 8
    mov bp, 1000
    call mke_read_resp
    mov bp, 2000
    call mke_get_status
    pop bp
    pop cx
    pop ax
    ret

; find a CR-56x drive. Tries the CD_PORTS bases (config.inc), ids 0-3.
; CF clear: S_BASE, S_ID, S_FAM set. Uses S_RESP.
mke_detect:
    push ax
    push bx
    push cx
    push si
    push bp
    mov si, mke_ports
.port:
    mov ax, [cs:si]
    add si, 2
    or ax, ax
    jz .none
    mov [S_BASE], ax
    xor bl, bl
.id:
    mov [S_ID], bl
    call mke_select
    call mke_flush
    mov al, 82h                 ; clear error; no answer = no drive
    call mke_cmd_simple
    mov cx, 9
    mov bp, 100
    call mke_read_resp
    or ax, ax
    jz .next_id
    mov al, 83h                 ; version: "CR-56x" + firmware
    call mke_cmd_simple
    mov cx, 12
    mov bp, 500
    call mke_read_resp
    cmp ax, 5
    jb .next_id
    cmp word [S_RESP], 'CR'
    jne .next_id
    cmp word [S_RESP+2], '-5'
    jne .next_id
    cmp byte [S_RESP+4], '6'
    jne .next_id
    mov byte [S_FAM], 1
    clc
    jmp .x
.next_id:
    inc bl
    cmp bl, 4
    jb .id
    jmp .port
.none:
    mov byte [S_FAM], 0FFh
    stc
.x:
    pop bp
    pop si
    pop cx
    pop bx
    pop ax
    ret

mke_ports: dw CD_PORTS, 0

; get the drive ready: status, clear errors, spin up, 2048-byte frames.
; CF set if there is no usable disc. AL = last status byte.
mke_prepare:
    DBG 'P'                     ; DEBUG: spin-up / mode select
    push cx
    push bp
    mov cx, 3                   ; a fresh disc may report "check" (media change) first
.st:
    mov al, 05h                 ; status
    call mke_cmd_simple
    mov bp, 4000
    call mke_get_status
    jc .fail
    test byte [S_STAT], 10h
    jz .ok_st
    call mke_read_error
    loop .st
.ok_st:
    test byte [S_STAT], 20h     ; spinning?
    jnz .spun
    mov al, 02h                 ; spin up (can take many seconds)
    call mke_cmd_simple
    mov bp, 16000
    call mke_get_status
    jc .fail
    test byte [S_STAT], 10h
    jz .spun
    call mke_read_error
.spun:
    test byte [S_STAT], 40h     ; disc in?
    jz .fail
    call mke_cmd_clear          ; mode select: 09 00 00 08 00 = 2048-byte frames
    mov byte [S_CMD+0], 09h
    mov byte [S_CMD+3], 08h
    call mke_cmd_send
    mov bp, 4000
    call mke_get_status
    jc .fail
    test byte [S_STAT], 10h
    jz .ok
    call mke_read_error
.ok:
    mov al, [S_STAT]
    pop bp
    pop cx
    clc
    ret
.fail:
    mov al, [S_STAT]
    pop bp
    pop cx
    stc
    ret

; read CX frames from LBA EAX to ES:DI, several frames per command; whole
; reads are retried up to 4 times from the frame that failed (the drive is
; re-prepared before the last tries). CF set on failure. ES, DI kept.
mke_read_to:
    pushad
    push es
    mov [S_RDLBA], eax
    mov [S_RDLEFT], cx
    mov byte [S_RDTRY], 4
.cmd:
    mov cx, [S_RDLEFT]
    or cx, cx
    jz .ok
    cmp cx, 16                  ; at most 16 frames (32 KB) per command
    jbe .n
    mov cx, 16
.n:
    mov eax, [S_RDLBA]
    add eax, 150                ; MSF starts at 00:02:00
    mov edx, eax
    shr edx, 16
    mov bx, 4500                ; 75 * 60 frames per minute
    div bx                      ; AX = M, DX = rem
    mov bl, al
    mov ax, dx
    mov dl, 75
    div dl                      ; AL = S, AH = F
    call mke_cmd_clear
    mov byte [S_CMD+0], 10h     ; READ: 10 M S F 00 cnt_hi cnt_lo
    mov [S_CMD+1], bl
    mov [S_CMD+2], al
    mov [S_CMD+3], ah
    mov [S_CMD+5], ch
    mov [S_CMD+6], cl
    call mke_cmd_send
.frame:
    mov ah, ST_RESULT | ST_DATA
    mov bp, 8000
    call mke_wait
    jc .err
    test al, ST_DATA
    jnz .result_instead
    mov ax, di                  ; normalise ES:DI
    shr ax, 4
    mov dx, es
    add dx, ax
    mov es, dx
    and di, 0Fh
    mov dx, [S_BASE]            ; data ready: select data, 2048 bytes, back to info
    inc dx
    mov al, 1
    out dx, al
    dec dx
    push cx
    mov cx, 2048
    rep insb
    pop cx
    inc dx
    xor al, al
    out dx, al
    inc dword [S_RDLBA]
    dec word [S_RDLEFT]
    loop .frame
    mov bp, 4000
    call mke_get_status
    jc .err
    test byte [S_STAT], 10h
    jnz .check
    mov byte [S_RDTRY], 4       ; progress: fresh tries for the next command
    jmp .cmd
.result_instead:
    mov cx, 16
    mov bp, 200
    call mke_read_resp
.check:
    call mke_read_error
.err:
    DBG 'R'                     ; DEBUG: read retried
    dec byte [S_RDTRY]
    jz .fail
    cmp byte [S_RDTRY], 2
    ja .cmd
    call mke_prepare            ; spin up / mode select again (e.g. new disc)
    jmp .cmd
.ok:
    pop es
    popad
    clc
    ret
.fail:
    pop es
    popad
    stc
    ret

; read CD frame EAX (LBA) into S_BUF. CF set on failure. Keeps S_CACHED in step.
mke_read_frame:
    push cx
    push di
    push es
    mov dword [S_CACHED], 0FFFFFFFFh
    push ds
    pop es
    mov di, S_BUF
    mov cx, 1
    call mke_read_to
    jc .x
    mov [S_CACHED], eax
.x:
    pop es
    pop di
    pop cx
    ret

; is a disc there and ready? CF clear = yes. Notes a change in S_CHANGED and
; re-prepares the drive after one.
mke_check:
    push ax
    push bp
    mov al, 05h
    call mke_cmd_simple
    mov bp, 2000
    call mke_get_status
    jc .no
    test byte [S_STAT], 10h
    jz .st
    call mke_read_error         ; sets S_CHANGED
    mov al, 05h
    call mke_cmd_simple
    mov bp, 2000
    call mke_get_status
    jc .no
.st:
    test byte [S_STAT], 40h     ; disc in?
    jz .no
    test byte [S_CHANGED], 2
    jz .ok
    mov dword [S_CACHED], 0FFFFFFFFh
    call mke_prepare
    jc .no
    and byte [S_CHANGED], 1
.ok:
    pop bp
    pop ax
    clc
    ret
.no:
    DBG 'N'                     ; DEBUG: not ready / no disc
    mov byte [S_CHANGED], 3
    pop bp
    pop ax
    stc
    ret
