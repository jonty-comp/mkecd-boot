; Stand-in OAKCDROM.SYS for tests: if it ever runs, the swap didn't happen.
; SPDX-License-Identifier: MIT
bits 16
org 0
    dd -1
    dw 0C800h
    dw strat
    dw intr
    db 'MSCD001 '
    dw 0
    db 0, 1
rq  dd 0
strat:
    mov [cs:rq], bx
    mov [cs:rq+2], es
    retf
intr:
    push ax
    push bx
    push si
    push es
    mov si, msg
.p: mov al, [cs:si]
    inc si
    or al, al
    jz .d
    mov ah, 0Eh
    mov bx, 7
    int 10h
    jmp .p
.d: les bx, [cs:rq]
    mov word [es:bx+3], 810Ch
    mov word [es:bx+0Eh], 0
    mov [es:bx+10h], cs
    pop es
    pop si
    pop bx
    pop ax
    retf
msg db 'FAKE OAKCDROM.SYS RAN: the MKECD swap did not happen', 13, 10, 0
    times 41000-($-$$) db 0E5h
