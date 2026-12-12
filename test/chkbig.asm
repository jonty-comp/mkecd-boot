; CHKBIG.COM - read D:\BIG.BIN through DOS and check its pattern: dword i of
; the file holds i. Prints "BIG.BIN OK <bytes hex>" or where it went wrong.
; SPDX-License-Identifier: MIT
cpu 386
bits 16
org 100h
    mov dx, fname
    mov ax, 3D00h
    int 21h
    jc open_fail
    mov bx, ax
    xor ebp, ebp                ; expected dword
.rd:
    mov dx, buf
    mov cx, 32768
    mov ah, 3Fh
    int 21h
    jc read_fail
    or ax, ax
    jz done
    mov cx, ax
    shr cx, 2
    mov si, buf
.ck:
    lodsd
    cmp eax, ebp
    jne bad
    inc ebp
    loop .ck
    jmp .rd
done:
    mov dx, m_ok
    call puts
    mov eax, ebp
    shl eax, 2
    call hex32
    jmp quit
bad:
    mov dx, m_bad
    call puts
    mov eax, ebp
    shl eax, 2
    call hex32
    jmp quit
open_fail:
    mov dx, m_open
    call puts
    jmp quit
read_fail:
    mov dx, m_read
    call puts
quit:
    mov dx, m_nl
    call puts
    mov ax, 4C00h
    int 21h
puts:
    mov ah, 9
    int 21h
    ret
hex32:
    mov cx, 8
.h:
    rol eax, 4
    push eax
    and al, 0Fh
    add al, '0'
    cmp al, '9'
    jbe .p
    add al, 7
.p:
    mov dl, al
    mov ah, 2
    int 21h
    pop eax
    loop .h
    ret
fname db 'D:\BIG.BIN', 0
m_ok   db 'BIG.BIN OK, bytes $'
m_bad  db 'BIG.BIN BAD at byte $'
m_open db 'BIG.BIN: open failed$'
m_read db 'BIG.BIN: read error$'
m_nl   db 13, 10, '$'
buf:
