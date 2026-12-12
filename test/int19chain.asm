; Test option ROM (2 KB) for INT 19h chaining: hooks INT 19h the way MKECD
; does (saves the vector it replaces in a 6-byte slot at 40:SLOT with a check
; word), and at boot prints a line and chains to the saved vector.
; Build: nasm -f bin -DSLOT=0F6h -o out/test-int19chain.raw test/int19chain.asm
; then tools/mkrom.py for the checksum. Load it at an address before or after
; MKECD to test both chain orders.
; SPDX-License-Identifier: MIT
cpu 386
bits 16
org 0
%ifndef SLOT
%define SLOT 0F6h
%endif
CHECK equ 0A55Ah

    db 55h, 0AAh, 4
    jmp near init

init:
    push ax
    push dx
    push si
    push es
    xor ax, ax
    mov es, ax
    mov ax, [es:19h*4]
    mov dx, [es:19h*4+2]
    mov [es:400h+SLOT], ax
    mov [es:400h+SLOT+2], dx
    add ax, dx
    xor ax, CHECK
    mov [es:400h+SLOT+4], ax
    mov word [es:19h*4], int19
    mov [es:19h*4+2], cs
    mov si, m_init
    call puts
    pop es
    pop si
    pop dx
    pop ax
    retf

int19:
    sti
    mov si, m_boot
    call puts
    xor ax, ax
    mov ds, ax
    mov ax, [400h+SLOT]
    mov dx, [400h+SLOT+2]
    mov bx, ax
    add bx, dx
    xor bx, CHECK
    cmp bx, [400h+SLOT+4]
    jne .bad
    push dx
    push ax
    retf
.bad:
    mov si, m_bad
    call puts
    hlt
    jmp .bad

puts:                           ; CS:SI
    cs lodsb
    or al, al
    jz .x
    mov ah, 0Eh
    mov bx, 7
    int 10h
    jmp puts
.x:
    ret

m_init: db 'INT19 TEST ROM: hooked INT 19h', 13, 10, 0
m_boot: db 13, 10, 'INT19 TEST ROM: INT 19h reached, chaining', 13, 10, 0
m_bad:  db 'INT19 TEST ROM: saved vector bad', 13, 10, 0

    times 2047-($-$$) db 0
    db 0
