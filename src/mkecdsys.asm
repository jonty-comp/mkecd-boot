; MKECD.SYS - DOS CD-ROM device driver (MSCDEX interface) for the MKECD
; option ROM. All drive work is done by the ROM through INT 13h drive E0h:
;   AH=41h  presence (BX=55AAh -> AA55h, DX='MK')
;   AH=42h  extended read, 2048-byte sectors
;   AH=48h  parameters (total sectors)
;   AH=10h  ready?  AH=16h  disc changed?
;
; Loaded either by the ROM in place of OAKCDROM.SYS (it then gets the same
; command line: DEVICE=OAKCDROM.SYS /D:MSCD001) or as a file of its own.
; Only /D:name is used; other options are ignored.
; SPDX-License-Identifier: MIT

cpu 386
bits 16
org 0

%include "config.inc"
CDDRV       equ CD_DRIVE

; ---------------------------------------------------------------- header
hdr:
    dd -1
    dw 0C800h                   ; character device, IOCTL, open/close
    dw strategy
    dw interrupt
dev_name:
    db 'MSCD001 '
    dw 0                        ; reserved
    db 0                        ; drive letter (MSCDEX fills it in)
    db 1                        ; units

req_ptr     dd 0
old_ss      dw 0
old_sp      dw 0
dap:
    db 10h, 0
dap_count   dw 0
dap_buf     dd 0
dap_lba     dd 0, 0
params      times 1Ah db 0

strategy:
    mov [cs:req_ptr], bx
    mov [cs:req_ptr+2], es
    retf

; ---------------------------------------------------------------- dispatcher
interrupt:
    pushf
    cli                         ; own stack: the ROM and BIOS need some room
    mov [cs:old_ss], ss
    mov [cs:old_sp], sp
    push cs
    pop ss
    mov sp, stack_top
    sti
    pushad
    push ds
    push es
    cld
    push cs
    pop ds
    les bx, [req_ptr]
    mov al, [es:bx+2]           ; command
    mov si, cmd_table
.find:
    mov ah, [si]
    cmp ah, 0FFh
    je .unknown
    cmp ah, al
    je .call
    add si, 3
    jmp .find
.call:
    call [si+1]                 ; returns AX = status (done bit added here)
    jmp .set
.unknown:
    mov ax, 8003h               ; error: unknown command
.set:
    les bx, [req_ptr]
    or ax, 0100h                ; done
    mov [es:bx+3], ax
    pop es
    pop ds
    popad
    cli
    mov ss, [cs:old_ss]
    mov sp, [cs:old_sp]
    popf
    retf

cmd_table:
    db 00h
    dw c_init
    db 03h
    dw c_ioctl_in
    db 07h
    dw c_ok                     ; input flush
    db 0Ch
    dw c_ok                     ; IOCTL output (eject, lock, reset ...): accept
    db 0Dh
    dw c_ok                     ; device open
    db 0Eh
    dw c_ok                     ; device close
    db 80h
    dw c_read_long
    db 82h
    dw c_ok                     ; read long prefetch
    db 83h
    dw c_ok                     ; seek
    db 0FFh

c_ok:
    xor ax, ax
    ret

; ---------------------------------------------------------------- IOCTL input
; ES:BX = request; control block at [ES:BX+0Eh], code in its first byte
c_ioctl_in:
    les di, [es:bx+0Eh]
    mov al, [es:di]
    cmp al, 0
    je .hdr
    cmp al, 1
    je .head
    cmp al, 6
    je .status
    cmp al, 7
    je .secsize
    cmp al, 8
    je .volsize
    cmp al, 9
    je .changed
    mov ax, 8003h
    ret
.hdr:                           ; return device header address
    mov word [es:di+1], 0
    mov [es:di+3], cs
    xor ax, ax
    ret
.head:                          ; location of head: unknown, say 0
    mov dword [es:di+2], 0
    xor ax, ax
    ret
.status:                        ; door unlocked, cooked only, read only, data only, HSG + Red Book
    mov dword [es:di+1], 00000202h
    push di
    mov ah, 10h
    call rom
    pop di
    jnc .st_ok
    or word [es:di+1], 0800h    ; no disc
.st_ok:
    xor ax, ax
    ret
.secsize:
    mov word [es:di+2], 2048
    xor ax, ax
    ret
.volsize:
    push es
    push di
    push cs
    pop ds
    mov si, params
    mov word [si], 1Ah
    mov ah, 48h
    call rom
    pop di
    pop es
    jc .notready
    mov eax, [params+10h]
    mov [es:di+1], eax
    xor ax, ax
    ret
.changed:                       ; 1 = not changed, -1 = changed
    push di
    mov ah, 16h
    call rom
    pop di
    mov byte [es:di+1], 1
    jnc .ch_x
    mov byte [es:di+1], 0FFh
.ch_x:
    xor ax, ax
    ret
.notready:
    mov ax, 8002h
    ret

; ---------------------------------------------------------------- READ LONG
c_read_long:
    cmp byte [es:bx+18h], 0     ; cooked only
    jne .bad
    mov cx, [es:bx+12h]
    jcxz .done
    mov eax, [es:bx+14h]
    cmp byte [es:bx+0Dh], 1     ; Red Book (frame, second, minute) -> HSG
    jne .hsg
    movzx edx, byte [es:bx+16h] ; minutes
    imul edx, 4500
    movzx esi, byte [es:bx+15h] ; seconds
    imul esi, 75
    add edx, esi
    movzx esi, al               ; frames
    add edx, esi
    sub edx, 150
    mov eax, edx
.hsg:
    mov [dap_lba], eax
    mov eax, [es:bx+0Eh]
    mov [dap_buf], eax
    mov [dap_count], cx
    mov si, dap
    mov ah, 42h
    call rom
    jc .fault
.done:
    xor ax, ax
    ret
.bad:
    mov ax, 8003h
    ret
.fault:
    mov ax, 800Bh               ; read fault
    ret

; INT 13h on the ROM's CD drive. DS:SI as needed. CF from the ROM.
rom:
    mov dl, CDDRV
    int 13h
    ret

; ---------------------------------------------------------------- stack
    align 2
    times 384 db 0
stack_top:
resident_end:

; ---------------------------------------------------------------- INIT
; (discarded after loading)
c_init:
    push es
    push bx
    mov ah, 41h                 ; is the MKECD ROM there?
    mov bx, 55AAh
    mov dx, CDDRV
    int 13h
    jc .absent
    cmp bx, 0AA55h
    jne .absent
    cmp dx, 'MK'
    jne .absent
    pop bx
    pop es
    push es
    push bx
    lds si, [es:bx+12h]         ; command line (after DEVICE=)
    call parse_name
    push cs
    pop ds
    mov si, msg_ok
    call print
    mov si, dev_name
    mov cx, 8
.pn:
    lodsb
    cmp al, ' '
    je .pe
    call printc
    loop .pn
.pe:
    mov si, msg_crlf
    call print
    pop bx
    pop es
    mov word [es:bx+0Eh], resident_end
    mov [es:bx+10h], cs
    xor ax, ax
    ret
.absent:
    push cs
    pop ds
    mov si, msg_absent
    call print
    pop bx
    pop es
    mov word [es:bx+0Eh], 0     ; don't stay
    mov [es:bx+10h], cs
    mov ax, 800Ch               ; general failure
    ret

; find "/D:name" in DS:SI (ends at CR, LF or 0) and put it in the header
parse_name:
.s:
    lodsb
    cmp al, 0
    je .x
    cmp al, 13
    je .x
    cmp al, 10
    je .x
    cmp al, '/'
    jne .s
    mov al, [si]
    and al, 0DFh
    cmp al, 'D'
    jne .s
    cmp byte [si+1], ':'
    jne .s
    add si, 2
    push es
    push cs
    pop es
    mov di, dev_name
    mov cx, 8
.c:
    lodsb
    cmp al, ' '
    jbe .pad
    cmp al, '/'
    je .pad
    cmp al, 'a'
    jb .st
    cmp al, 'z'
    ja .st
    sub al, 20h
.st:
    stosb
    loop .c
    jmp .done
.pad:
    mov al, ' '
    rep stosb
.done:
    pop es
.x:
    ret

print:                          ; CS:SI, 0-terminated, via BIOS teletype
    cs lodsb
    or al, al
    jz .x
    call printc
    jmp print
.x:
    ret
printc:
    push ax
    push bx
    mov ah, 0Eh
    mov bx, 7
    int 10h
    pop bx
    pop ax
    ret

msg_ok      db 'MKECD.SYS 1.0: CD-ROM (MKE, via option ROM) as ', 0
msg_crlf    db 13, 10, 0
msg_absent  db 'MKECD.SYS: MKECD option ROM not active, driver not installed', 13, 10, 0
