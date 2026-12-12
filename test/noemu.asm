; El Torito no-emulation test loader (3 KB = 6 virtual sectors, so the ROM
; has to load across two CD frames). Checks, printing each result:
;   - DL (the ROM boots no-emulation images with DL = E0h)
;   - the whole image arrived (signature in its last 4 bytes)
;   - INT 13h 4B01h with DL = 7Fh (spec packet: media, drive, image LBA, count)
;   - INT 13h 41h / 48h on the boot drive (EDD present, volume size, 2048)
;   - INT 13h 42h: 9 frames (LBA 16-25) in one call to 1F00:1000; checks the
;     two volume descriptors and that frame 24 is this loader
;   - INT 13h 42h: README.TXT (LBA 23), printed
; Built by build.sh into out/test-noemu.iso with tools/mkiso.py --noemu.
; SPDX-License-Identifier: MIT
bits 16
org 7C00h

start:
    cli
    xor ax, ax
    mov ds, ax
    mov es, ax
    mov ss, ax
    mov sp, 7C00h
    sti
    cld
    mov [drive], dl
    mov si, m_hello
    call puts
    mov al, dl
    call hex8

    mov si, m_load
    call puts
    mov si, m_ok
    cmp dword [end_sig], 'END!'
    je .ld
    mov si, m_bad
.ld:
    call puts
    call crlf

    ; El Torito status, "any drive"
    mov ax, 4B01h
    mov dl, 7Fh
    mov si, spec
    mov byte [si], 13h
    int 13h
    jc .e4b
    mov si, m_spec
    call puts
    mov al, [spec+1]
    call hex8
    mov si, m_drv
    call puts
    mov al, [spec+2]
    call hex8
    mov si, m_lba
    call puts
    mov eax, [spec+4]
    call hex32
    mov si, m_cnt
    call puts
    mov ax, [spec+0Eh]
    call hex16
    call crlf
    jmp .t41
.e4b:
    mov si, m_e4b
    call fail

.t41:
    mov ah, 41h
    mov bx, 55AAh
    mov dl, [drive]
    int 13h
    jc .e41
    mov cx, ax                  ; AH = EDD version
    mov si, m_ext
    call puts
    mov ax, bx
    call hex16
    mov al, ' '
    call putc
    mov al, ch
    call hex8
    jmp .t48
.e41:
    mov si, m_e41
    call fail
.t48:
    mov word [params], 1Ah
    mov ah, 48h
    mov dl, [drive]
    mov si, params
    int 13h
    jc .e48
    mov si, m_size
    call puts
    mov eax, [params+10h]
    call hex32
    mov si, m_bps
    call puts
    mov ax, [params+18h]
    call hex16
    call crlf
    jmp .t42
.e48:
    mov si, m_e48
    call fail

.t42:
    mov word [dap+2], 10        ; 10 frames, LBA 16..25, to 1F00:1000 (= 2000:0000)
    mov word [dap+4], 1000h
    mov word [dap+6], 1F00h
    mov dword [dap+8], 16
    mov ah, 42h
    mov dl, [drive]
    mov si, dap
    int 13h
    jc .e42
    mov ax, 2000h
    mov es, ax
    mov si, m_multi
    call puts
    mov si, m_bad16
    cmp dword [es:0001h], 'CD00'        ; LBA 16: primary volume descriptor
    jne .mr
    mov si, m_bad17
    cmp dword [es:0801h], 'CD00'        ; LBA 17: El Torito boot record
    jne .mr
    mov si, m_bad24
    cmp dword [es:4000h+end_sig-start], 'END!'  ; LBA 24-25: this loader (3 KB)
    jne .mr
    mov si, start                       ; its code (variables have changed)
    mov di, 4000h
    mov cx, 32
    repe cmpsw
    jne .mr
    mov si, m_ok
.mr:
    call puts
    call crlf

    mov word [dap+2], 1         ; README.TXT at LBA 23 -> 3000:0000
    mov word [dap+4], 0
    mov word [dap+6], 3000h
    mov dword [dap+8], 23
    mov ah, 42h
    mov dl, [drive]
    mov si, dap
    int 13h
    jc .e42
    push ds
    mov ax, 3000h
    mov ds, ax
    xor si, si
.rd:
    lodsb
    cmp al, 13
    je .rdx
    call putc
    jmp .rd
.rdx:
    pop ds
    call crlf
    mov si, m_done
    call puts
    jmp halt
.e42:
    mov si, m_e42
    call fail

fail:
    call puts
    mov al, ah
    call hex8
    call crlf
halt:
    hlt
    jmp halt

puts:
    lodsb
    or al, al
    jz .x
    call putc
    jmp puts
.x:
    ret
crlf:
    mov al, 13
    call putc
    mov al, 10
putc:
    push ax
    push bx
    mov ah, 0Eh
    mov bx, 7
    int 10h
    pop bx
    pop ax
    ret
hex32:
    push eax
    shr eax, 16
    call hex16
    pop eax
hex16:
    push ax
    mov al, ah
    call hex8
    pop ax
hex8:
    push ax
    shr al, 4
    call .nib
    pop ax
.nib:
    push ax
    and al, 0Fh
    add al, '0'
    cmp al, '9'
    jbe .p
    add al, 7
.p:
    call putc
    pop ax
    ret

m_hello: db 13, 10, 'NOEMU TEST: DL=', 0
m_load:  db '  whole image loaded: ', 0
m_ok:    db 'OK', 0
m_bad:   db 'BAD', 0
m_bad16: db 'BAD (LBA 16)', 0
m_bad17: db 'BAD (LBA 17)', 0
m_bad24: db 'BAD (LBA 24)', 0
m_spec:  db '4B01 media=', 0
m_drv:   db ' drive=', 0
m_lba:   db ' lba=', 0
m_cnt:   db ' count=', 0
m_ext:   db '41h: BX=', 0
m_size:  db ' 48h: sectors=', 0
m_bps:   db ' bytes/sector=', 0
m_multi: db '42h 10 frames: ', 0
m_done:  db 'NOEMU TEST DONE', 0
m_e4b:   db '4B01 failed, AH=', 0
m_e41:   db '41h failed, AH=', 0
m_e48:   db '48h failed, AH=', 0
m_e42:   db '42h failed, AH=', 0

drive:   db 0
dap:     db 10h, 0
         times 14 db 0
spec:    times 13h db 0
params:  times 1Ah db 0

    times 3072-4-($-$$) db 0
end_sig: db 'END!'
