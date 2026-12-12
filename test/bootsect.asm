; Boot sector for the El Torito floppy-emulation test image (1.44 MB).
; Prints DL, then reads three sectors through INT 13h (LBA 1, the middle and
; the last) and prints the marker that mkiso.py wrote at the start of each, so
; the emulation's CHS->CD mapping is checked end to end. Then halts.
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
    mov si, msg_hello
    call puts
    mov al, dl
    call hex8
    call crlf

    ; (cylinder, head, sector) for LBA 1, 1439, 2879
    mov cx, 0002h               ; C0 S2
    mov dh, 0
    call test_read
    mov cx, (39 << 8) | 18      ; LBA 1439 = C39 H1 S18
    mov dh, 1
    call test_read
    mov cx, (79 << 8) | 18      ; LBA 2879 = C79 H1 S18
    mov dh, 1
    call test_read

    mov si, msg_done
    call puts
.halt:
    hlt
    jmp .halt

; read one sector at CX/DH to 0000:8000 and print its marker string
test_read:
    mov bx, 8000h
    mov dl, [drive]
    mov ax, 0201h
    int 13h
    jc .err
    mov si, 8000h
    call puts
    call crlf
    ret
.err:
    mov si, msg_err
    call puts
    mov al, ah
    call hex8
    call crlf
    ret

puts:
    lodsb
    or al, al
    jz .x
    mov ah, 0Eh
    mov bx, 7
    int 10h
    jmp puts
.x:
    ret

crlf:
    mov si, msg_crlf
    jmp puts

hex8:
    push ax
    shr al, 4
    call .n
    pop ax
.n:
    and al, 0Fh
    add al, '0'
    cmp al, '9'
    jbe .p
    add al, 7
.p:
    mov ah, 0Eh
    mov bx, 7
    int 10h
    ret

drive:     db 0
msg_hello: db 13, 10, 'El Torito floppy-emulation test: booted, DL=', 0
msg_err:   db 'INT 13h read error AH=', 0
msg_done:  db 'Test image done (system halted).', 13, 10, 0
msg_crlf:  db 13, 10, 0

    times 510-($-$$) db 0
    dw 0AA55h
