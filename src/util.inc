; util.inc - screen output and delays for the MKECD option ROM.
; All strings live in the ROM (CS). Nothing here touches DS or ES.
; SPDX-License-Identifier: MIT

%macro PRINT 1+
    call print_inline
    db %1, 0
%endmacro

%macro POST 1
%if POST_PORT
    push ax
    mov al, %1
    out POST_PORT, al
    pop ax
%endif
%endmacro

; DEBUG builds: show one character on screen (BIOS teletype) for ROM events
%macro DBG 1
%ifdef DEBUG
    push ax
    mov al, %1
    call putc
    pop ax
%endif
%endmacro

; PRINT macro target: the string follows the call
print_inline:
    push bp
    mov bp, sp
    push si
    mov si, [bp+2]
    call puts
    mov [bp+2], si
    pop si
    pop bp
    ret

; print zero-terminated string at cs:si; si ends after the terminator
puts:
    push ax
.l:
    mov al, [cs:si]
    inc si
    or al, al
    jz .x
    call putc
    jmp .l
.x:
    pop ax
    ret

putc:
    push ax
    push bx
    mov ah, 0Eh
    mov bx, 0007h
    int 10h
    pop bx
    pop ax
    ret

putc_printable:
    cmp al, 20h
    jb .dot
    cmp al, 7Eh
    jbe putc
.dot:
    push ax
    mov al, '.'
    call putc
    pop ax
    ret

crlf:
    push ax
    mov al, 13
    call putc
    mov al, 10
    call putc
    pop ax
    ret

hex32:
    push eax
    shr eax, 16
    call hex16
    pop eax
hex16:
    xchg al, ah
    call hex8
    xchg al, ah
hex8:
    push ax
    shr al, 4
    call .nib
    pop ax
    push ax
    call .nib
    pop ax
    ret
.nib:
    and al, 0Fh
    add al, '0'
    cmp al, '9'
    jbe .p
    add al, 7
.p:
    jmp putc

; ~10 ms, timed off port 61h refresh toggles (bounded if the toggle is missing)
delay10ms:
    push ax
    push bx
    push cx
    mov cx, 667
.e:
    in al, 61h
    and al, 10h
    mov ah, al
    mov bl, 0
.p:
    in al, 61h
    and al, 10h
    cmp al, ah
    jne .n
    dec bl
    jnz .p
.n:
    loop .e
    pop cx
    pop bx
    pop ax
    ret

; wait up to CX * 10 ms for a key. CF clear + AX = key if one was pressed.
wait_key_timed:
.w:
    mov ah, 1
    int 16h
    jnz .k
    call delay10ms
    loop .w
    stc
    ret
.k:
    xor ah, ah
    int 16h
    clc
    ret
