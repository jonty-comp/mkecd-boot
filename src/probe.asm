; mkecd probe ROM - stage A of the MKE CD-ROM boot option ROM
; (docs/design.md).
;
; Finds a Panasonic/MKE drive on a Creative (sbpcd "type 1") CD interface,
; prints its version string, spins it up, sets 2048-byte frames and reads
; sectors 16/17 plus the El Torito boot catalog, dumping what it gets.
; Hooks nothing: it returns to the BIOS when done, under either BIOS.
;
; Protocol facts from Linux drivers/cdrom/sbpcd.c (fam1 = CR-562/563).
; Ports: base+0 cmd out / info+data in, base+1 status in / select-info-data out,
;        base+2 reset out, base+3 drive select out.
; Status bits are active LOW: bit2 = result ready, bit1 = data ready.
;
; Every wait is bounded (timed off port 61h refresh toggles, with a
; poll-count cap in case the toggle is not there).
; POST codes on POST_PORT (config.inc): C0 start, C1 probing port, C2 drive found,
; C3 status, C4 spin-up, C5 mode select, C6 capacity, C7 read 16, C8 read 17,
; C9 boot catalog, CE no drive found, CF done.
;
; Scratch RAM: segment 2000h (128K), used only while this code runs.
; SPDX-License-Identifier: MIT

cpu 386
bits 16
org 0

%include "config.inc"

ROM_BLOCKS  equ ROM_SIZE_KB*2
WS          equ 2000h           ; scratch segment
BUF         equ 0000h           ; 2048-byte frame buffer
V_BASE      equ 0800h           ; word: port base
V_ID        equ 0802h           ; byte: drive id
V_FAM       equ 0803h           ; byte: 1 = CR-56x, 0 = CR-52x, 2 = CD200, FF = unknown
V_STAT      equ 0804h           ; byte: last status byte
V_CATLBA    equ 0808h           ; dword: boot catalog LBA
RESP        equ 0810h           ; 32-byte response buffer
CMD         equ 0830h           ; 7-byte command buffer

%ifndef WAIT_10MS
%define WAIT_10MS 1500          ; end-of-probe pause (15 s); emulator tests use -DWAIT_10MS=100
%endif

ST_RESULT   equ 04h
ST_DATA     equ 02h

%macro PRINT 1+
    call print_inline
    db %1, 0
%endmacro

%macro POST 1
%if POST_PORT
    mov al, %1
    out POST_PORT, al
%endif
%endmacro

; ---------------------------------------------------------------- header
    db 55h, 0AAh, ROM_BLOCKS
    jmp near init
    times 18h-($-$$) db 0
    dw 0                        ; 18h: no PCI data structure
    dw 0                        ; 1Ah: no PnP header (probe never registers a BEV)
signature:
    db 'MKECD probe 0.1', 0

; ---------------------------------------------------------------- init
init:
    pushf
    pushad
    push ds
    push es
    cld
    push cs
    pop ds
    mov ax, WS
    mov es, ax
    POST 0C0h

    PRINT 13, 10, 'MKECD probe 0.1 - Panasonic/MKE CD-ROM on Creative interface', 13, 10

    mov si, port_list
.next_port:
    lodsw
    or ax, ax
    jz .none
    mov [es:V_BASE], ax
    push si
    call probe_port             ; CF clear = drive found
    pop si
    jc .next_port
    POST 0C2h
    call drive_tests
    jmp .done

.none:
    POST 0CEh
    PRINT 'No MKE drive found at 230/250/260/270.', 13, 10

.done:
    POST 0CFh
    call wait_key
    pop es
    pop ds
    popad
    popf
    retf

port_list:  dw CD_PORTS, 0

; ---------------------------------------------------------------- probe one port
; in: [V_BASE]. CF clear if a drive answered the version command.
probe_port:
    POST 0C1h
    PRINT 'Port '
    mov ax, [es:V_BASE]
    call hex16
    mov dx, ax
    inc dx
    in al, dx
    PRINT ': status '
    call hex8                   ; idle MKE status reads FF (all active-low bits clear)
    call crlf
    xor bl, bl                  ; drive id 0..3
.next_id:
    mov [es:V_ID], bl
    call select_drive
    call flush_result
    PRINT '  id '
    mov al, bl
    call hex8
    ; clear any pending error (CMD 82h, up to 9 bytes)
    mov al, 82h
    call cmd_simple
    mov cx, 9
    mov bp, 300
    call read_resp
    PRINT ' err:'
    call dump_resp
    or ax, ax                   ; no answer to 82h: no drive at this id
    jnz .ask_version
    call crlf
    jmp .no_drive
.ask_version:
    ; read version (CMD 83h, up to 12 bytes)
    mov al, 83h
    call cmd_simple
    mov cx, 12
    mov bp, 1000
    call read_resp
    PRINT ' ver:'
    call dump_resp
    call crlf
    or ax, ax
    jz .no_drive
    push ax
    call classify
    pop ax
    cmp byte [es:V_FAM], 0FFh
    jne .found
.no_drive:
    inc bl
    cmp bl, 4
    jb .next_id
    stc
    ret
.found:
    PRINT '  version string: "'
    mov cx, ax
    mov di, RESP
.vs:
    mov al, [es:di]
    call putc_printable
    inc di
    loop .vs
    PRINT '"', 13, 10
    clc
    ret

; Classify RESP (AX = byte count) into V_FAM.
classify:
    push si
    push di
    push cx
    mov byte [es:V_FAM], 0FFh
    mov di, RESP
    mov si, str_cr56
    mov cx, 5
    call match
    jne .c0
    mov byte [es:V_FAM], 1
    PRINT '  family: CR-56x (fam1)', 13, 10
    jmp .cd
.c0:
    mov di, RESP
    mov si, str_matshita
    mov cx, 8
    call match
    jne .c2
    mov byte [es:V_FAM], 0
    PRINT '  family: CR-52x (fam0) - reads not supported by this probe', 13, 10
    jmp .cd
.c2:
    mov di, RESP
    mov si, str_cd200
    mov cx, 5
    call match
    jne .cd
    mov byte [es:V_FAM], 2
    PRINT '  family: CD200 (fam2) - reads not supported by this probe', 13, 10
.cd:
    pop cx
    pop di
    pop si
    ret

; compare CX bytes cs:si with es:di; ZF set if equal
match:
    push si
    push di
.m:
    mov al, [cs:si]
    cmp al, [es:di]
    jne .x
    inc si
    inc di
    loop .m
    cmp al, al                  ; all matched: ZF=1 (the incs above clobber ZF)
.x:
    pop di
    pop si
    ret

str_cr56:     db 'CR-56'
str_matshita: db 'MATSHITA'
str_cd200:    db 'CD200'

; ---------------------------------------------------------------- tests on the found drive
drive_tests:
    cmp byte [es:V_FAM], 1
    je .fam1
    ret
.fam1:
    ; status (05h -> 1 status byte)
    POST 0C3h
    mov al, 05h
    call cmd_simple
    call get_status
    PRINT '  status: '
    call show_status
    test byte [es:V_STAT], 10h
    jz .no_err1
    call read_error
.no_err1:
    ; spin up if not spinning (02h -> 1 status byte, up to 16 s)
    test byte [es:V_STAT], 20h
    jnz .spinning
    POST 0C4h
    PRINT '  spinning up...', 13, 10
    mov al, 02h
    call cmd_simple
    mov bp, 16000
    call get_status_t
    PRINT '  after spin-up: '
    call show_status
    test byte [es:V_STAT], 10h
    jz .spinning
    call read_error
.spinning:
    ; mode select: 2048-byte frames (09 00 00 08 00)
    POST 0C5h
    call cmd_clear
    mov byte [es:CMD+0], 09h
    mov byte [es:CMD+3], 08h
    call cmd_send
    call get_status
    PRINT '  mode select 2048: '
    call show_status
    test byte [es:V_STAT], 10h
    jz .cap
    call read_error
.cap:
    ; capacity (85h -> 5 bytes + status)
    POST 0C6h
    mov al, 85h
    call cmd_simple
    mov cx, 5
    mov bp, 2000
    call read_resp
    PRINT '  capacity (M S F ..):'
    call dump_resp
    call crlf
    call get_status

    ; sector 16: primary volume descriptor
    POST 0C7h
    PRINT '  LBA 16 (expect 01 "CD001"):', 13, 10
    mov eax, 16
    call read_frame
    jc .out
    mov cx, 48
    call dump_buf

    ; sector 17: El Torito boot record
    POST 0C8h
    PRINT '  LBA 17 (expect 00 "CD001" 01 "EL TORITO SPECIFICATION"):', 13, 10
    mov eax, 17
    call read_frame
    jc .out
    mov cx, 80
    call dump_buf
    mov di, BUF+7
    mov si, str_eltorito
    mov cx, 23
    call match
    jne .not_bootable
    mov eax, [es:BUF+47h]
    mov [es:V_CATLBA], eax
    PRINT '  El Torito boot record found, catalog at LBA '
    call hex32
    call crlf

    ; boot catalog
    POST 0C9h
    mov eax, [es:V_CATLBA]
    call read_frame
    jc .out
    PRINT '  boot catalog (validation + default entry):', 13, 10
    mov cx, 64
    call dump_buf
    call show_default_entry
    PRINT '  Probe OK: drive, mode select and reads all work.', 13, 10
.out:
    ret
.not_bootable:
    PRINT '  No El Torito boot record (disc not bootable?)', 13, 10
    ret

str_eltorito: db 'EL TORITO SPECIFICATION'

show_default_entry:
    cmp word [es:BUF+1Eh], 0AA55h
    je .v
    PRINT '  validation entry key 55 AA missing!', 13, 10
.v:
    PRINT '  default entry: boot ind '
    mov al, [es:BUF+20h]
    call hex8
    PRINT ' media '
    mov al, [es:BUF+21h]
    call hex8
    mov bx, media_names
    movzx si, al
    and si, 0Fh
    cmp si, 4
    jbe .mn
    mov si, 5
.mn:
    shl si, 1
    mov si, [cs:bx+si]
    PRINT ' ('
    call puts
    PRINT ') load seg '
    mov ax, [es:BUF+22h]
    call hex16
    PRINT ' sectors '
    mov ax, [es:BUF+26h]
    call hex16
    PRINT ' image LBA '
    mov eax, [es:BUF+28h]
    call hex32
    call crlf
    ret

media_names: dw m_noemu, m_12, m_144, m_288, m_hd, m_unk
m_noemu: db 'no emulation', 0
m_12:    db '1.2M floppy', 0
m_144:   db '1.44M floppy', 0
m_288:   db '2.88M floppy', 0
m_hd:    db 'hard disk', 0
m_unk:   db 'unknown', 0

; ---------------------------------------------------------------- drive protocol (fam1)
; read error (82h -> 8 bytes + status)
read_error:
    mov al, 82h
    call cmd_simple
    mov cx, 8
    mov bp, 1000
    call read_resp
    PRINT '  read error:'
    call dump_resp
    call crlf
    call get_status
    ret

; read one 2048-byte frame. EAX = LBA. Data to es:BUF. CF set on failure.
read_frame:
    push eax
    PRINT '    read LBA '
    call hex32
    pop eax
    add eax, 150                ; MSF starts at 00:02:00
    mov edx, eax
    shr edx, 16
    mov cx, 4500                ; 75 * 60 frames per minute
    div cx                      ; AX = M, DX = rem
    push ax
    mov ax, dx
    mov cl, 75
    div cl                      ; AL = S, AH = F
    call cmd_clear
    mov [es:CMD+2], al
    mov [es:CMD+3], ah
    pop ax
    mov [es:CMD+1], al
    mov byte [es:CMD+0], 10h    ; CMD1_READ: 10 M S F 00 cnt_hi cnt_lo
    mov byte [es:CMD+6], 1
    call cmd_send
    mov ah, ST_RESULT | ST_DATA
    mov bp, 8000
    call wait_ready
    jc .timeout
    test al, ST_DATA
    jnz .result_instead
    ; data ready: select data, read 2048 bytes, back to info
    mov dx, [es:V_BASE]
    inc dx
    mov al, 1
    out dx, al
    dec dx
    mov di, BUF
    mov cx, 2048
    rep insb
    inc dx
    xor al, al
    out dx, al
    call get_status
    PRINT ' ok, status '
    mov al, [es:V_STAT]
    call hex8
    call crlf
    clc
    ret
.result_instead:
    mov cx, 16
    mov bp, 200
    call read_resp
    PRINT ' FAILED, drive answered:'
    call dump_resp
    call crlf
    call read_error
    stc
    ret
.timeout:
    PRINT ' FAILED: timeout, status '
    call hex8
    call crlf
    stc
    ret

; read one status byte (4 s) into V_STAT. CF set on timeout.
get_status:
    mov bp, 4000
get_status_t:
    mov cx, 1
    call read_resp
    or ax, ax
    jz .to
    mov al, [es:RESP]
    mov [es:V_STAT], al
    clc
    ret
.to:
    mov byte [es:V_STAT], 0
    stc
    ret

show_status:
    mov al, [es:V_STAT]
    call hex8
    PRINT ' ['
    mov bl, al
    test bl, 80h
    jz .a
    PRINT ' door-closed'
.a: test bl, 40h
    jz .b
    PRINT ' disc-in'
.b: test bl, 20h
    jz .c
    PRINT ' spinning'
.c: test bl, 10h
    jz .d
    PRINT ' CHECK'
.d: test bl, 08h
    jz .e
    PRINT ' busy'
.e: test bl, 04h
    jz .f
    PRINT ' locked'
.f: test bl, 01h
    jz .g
    PRINT ' disc-ok'
.g: PRINT ' ]', 13, 10
    ret

; drive select: Creative cards swap the two id bits
select_drive:
    push ax
    push dx
    mov al, [es:V_ID]
    mov ah, al
    and al, 1
    shl al, 1
    shr ah, 1
    and ah, 1
    or al, ah
    mov dx, [es:V_BASE]
    add dx, 3
    out dx, al
    sub dx, 2
    xor al, al                  ; base+1 <- 0: read info, not data
    out dx, al
    pop dx
    pop ax
    ret

; drain any pending result bytes (at most 64)
flush_result:
    push ax
    push cx
    push dx
    mov cx, 64
    mov dx, [es:V_BASE]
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

cmd_clear:
    push ax
    push cx
    push di
    mov di, CMD
    mov cx, 7
    xor al, al
    rep stosb
    pop di
    pop cx
    pop ax
    ret

; send AL followed by six zero bytes
cmd_simple:
    call cmd_clear
    mov [es:CMD], al
; send the 7 bytes at es:CMD
cmd_send:
    push ax
    push cx
    push dx
    push si
    call flush_result
    mov dx, [es:V_BASE]
    mov si, CMD
    mov cx, 7
.s:
    mov al, [es:si]
    out dx, al
    inc si
    loop .s
    pop si
    pop dx
    pop cx
    pop ax
    ret

; read up to CX result bytes into es:RESP, BP = timeout (ms) per byte.
; returns AX = bytes read.
read_resp:
    push bx
    push cx
    push dx
    push di
    mov di, RESP
    xor bx, bx
.r:
    mov ah, ST_RESULT
    call wait_ready
    jc .x
    mov dx, [es:V_BASE]
    in al, dx
    mov [es:di], al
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

; wait until any status bit in AH goes low. BP = timeout in ms.
; returns AL = status, CF set on timeout.
wait_ready:
    push bx
    push cx
    push dx
    push si
    push bp
    mov dx, [es:V_BASE]
    inc dx
    mov si, bp                  ; SI = ms left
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

; ---------------------------------------------------------------- end-of-probe pause
wait_key:
    PRINT 'Press a key to continue (continues by itself in 15 s)...'
    mov cx, WAIT_10MS
.w:
    mov ah, 1
    int 16h
    jnz .k
    call delay10ms
    loop .w
    jmp .x
.k:
    xor ah, ah
    int 16h
.x:
    call crlf
    ret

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

; ---------------------------------------------------------------- output
; PRINT macro target: string follows the call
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

; print " xx xx ..." for AX bytes of RESP
dump_resp:
    push ax
    push cx
    push si
    mov cx, ax
    mov si, RESP
    jcxz .none
.d:
    mov al, ' '
    call putc
    mov al, [es:si]
    call hex8
    inc si
    loop .d
    jmp .x
.none:
    PRINT ' (none)'
.x:
    pop si
    pop cx
    pop ax
    ret

; hex + ASCII dump of CX bytes from es:BUF, 16 per line
dump_buf:
    push ax
    push bx
    push cx
    push si
    mov si, BUF
.line:
    PRINT '    '
    mov ax, si
    call hex16
    mov al, ':'
    call putc
    mov bx, 16
    cmp cx, bx
    jae .n
    mov bx, cx
.n:
    push cx
    push si
    mov cx, bx
.h:
    mov al, ' '
    call putc
    mov al, [es:si]
    call hex8
    inc si
    loop .h
    PRINT '  '
    pop si
    mov cx, bx
.a:
    mov al, [es:si]
    call putc_printable
    inc si
    loop .a
    call crlf
    pop cx
    sub cx, bx
    jnz .line
    pop si
    pop cx
    pop bx
    pop ax
    ret

; ---------------------------------------------------------------- pad; checksum byte set by mkrom.py
    times (ROM_BLOCKS*512)-1-($-$$) db 0FFh
    db 0
