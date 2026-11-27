; RM9511 - the AM9511 maths unit on the LINK 480Z's option board
; Copyright (C) 2026 Daniel Jameson
;
; This program is free software: you can redistribute it and/or modify
; it under the terms of the GNU General Public License as published by
; the Free Software Foundation, either version 3 of the License, or
; (at your option) any later version.
;
; This program is distributed in the hope that it will be useful,
; but WITHOUT ANY WARRANTY; without even the implied warranty of
; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
; GNU General Public License for more details.
;
; You should have received a copy of the GNU General Public License
; along with this program.  If not, see <https://www.gnu.org/licenses/>.

; ---------------------------------------------------------------------------------------------
; Screen, keyboard and timing.
;
; Text: OUT (C) with C = row 0..23 and B = column 0..79. Keys come through the BDOS (direct
; console I/O), so CP/M's own keyboard interrupt is left in charge. Time is counted in frames by
; polling the frame-blank status (port 19h bit 1, 50 Hz).
;
; HRG memory only takes CPU writes in a line blank or with the memory "open" (mode bit 6 clear,
; which blanks the graphics). So graphics go into a queue of (row, column, byte) entries, which is
; sent in frame blanks with the memory open. Bulk clears open the memory while the screen is dark.
; ---------------------------------------------------------------------------------------------

CTL2    equ 1Ah             ; bit 7 = 80 columns
STATUS  equ 19h             ; bit 1 = frame blank
HRG_Y   equ 38h
HRG_X   equ 39h
HRG_CTL equ 3Ah
HRG_DAT equ 3Bh
MODE_OFF  equ 66h           ; graphics off, text on
MODE_MED  equ 76h           ; medium resolution 160 x 96 x 16 (page 0)
MODE_HIGH equ 57h           ; high resolution 320 x 192 x 4 (the ROM's own value)

; ---- text --------------------------------------------------------------------------------------
cls:                        ; clear the whole text screen, cursor home
        ld c,0
.r:     ld b,80
        ld a,' '
.c:     dec b
        out (c),a
        jr nz,.c
        inc c
        ld a,c
        cp 24
        jr nz,.r
        ld bc,0
        ld (cursor),bc
        ret

clear_rows:                 ; clear rows C .. D-1
.r:     ld b,80
        ld a,' '
.c:     dec b
        out (c),a
        jr nz,.c
        inc c
        ld a,c
        cp d
        jr nz,.r
        ret

at:                         ; cursor to column B, row C
        ld (cursor),bc
        ret

putc:                       ; A at the cursor; keeps everything but AF
        push bc
        ld bc,(cursor)
        out (c),a
        inc b
        ld (cursor),bc
        pop bc
        ret

puts:                       ; HL -> text, 0-terminated
        ld a,(hl)
        inc hl
        or a
        ret z
        call putc
        jr puts

spaces:                     ; B spaces
        ld a,' '
        call putc
        djnz spaces
        ret

tab:                        ; move the cursor to column A
        ld (cursor+1),a
        ret

; Print an unsigned 16-bit number (HL), no leading zeros.
print_u16:
        ld de,10000
        xor a
        ld (lead),a
        call .dig
        ld de,1000
        call .dig
        ld de,100
        call .dig
        ld de,10
        call .dig
        ld a,l
        add a,'0'
        jp putc
.dig:   ld a,'0'-1
.d:     inc a
        or a
        sbc hl,de
        jr nc,.d
        add hl,de
        cp '0'
        jr nz,.p
        ld e,a
        ld a,(lead)
        or a
        ret z
        ld a,e
.p:     call putc
        ld a,1
        ld (lead),a
        ret

print_s16:                  ; signed 16-bit (HL)
        bit 7,h
        jr z,print_u16
        ld a,'-'
        call putc
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        jr print_u16

; Print a signed 32-bit number at (HL, 4 bytes, low first), no leading zeros.
print_s32:
        ld de,num32
        ld bc,4
        ldir
        ld a,(num32+3)
        bit 7,a
        jr z,.pos
        ld a,'-'
        call putc
        ld hl,num32         ; negate
        ld b,4
        scf
.ng:    ld a,(hl)
        cpl
        adc a,0
        ld (hl),a
        inc hl
        djnz .ng
.pos:   xor a
        ld (lead),a
        ld ix,pow10
        ld b,10
.dig:   push bc
        ld c,'0'-1
.sub:   inc c               ; num32 -= 10^k while it stays >= 0
        ld hl,num32
        ld a,(hl)
        sub (ix+0)
        ld (hl),a
        inc hl
        ld a,(hl)
        sbc a,(ix+1)
        ld (hl),a
        inc hl
        ld a,(hl)
        sbc a,(ix+2)
        ld (hl),a
        inc hl
        ld a,(hl)
        sbc a,(ix+3)
        ld (hl),a
        jr nc,.sub
        ld hl,num32         ; went below: add it back
        ld a,(hl)
        add a,(ix+0)
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,(ix+1)
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,(ix+2)
        ld (hl),a
        inc hl
        ld a,(hl)
        adc a,(ix+3)
        ld (hl),a
        ld a,c              ; the digit
        pop bc
        cp '0'
        jr nz,.put
        ld e,a
        ld a,b
        cp 1
        ld a,e
        jr z,.put           ; the last digit always shows
        ld a,(lead)
        or a
        jr z,.nx
        ld a,e
.put:   call putc
        ld a,1
        ld (lead),a
.nx:    ld de,4
        add ix,de
        djnz .dig
        ret

pow10:  dd 1000000000, 100000000, 10000000, 1000000, 100000, 10000, 1000, 100, 10, 1

; Print HL tenths as "nnn.n".
print_tenths:
        ld c,10
        call div16_8        ; HL = HL / 10, A = remainder
        push af
        call print_u16
        ld a,'.'
        call putc
        pop af
        add a,'0'
        jp putc

div16_8:                    ; HL = HL / C, A = remainder
        xor a
        ld b,16
.l:     add hl,hl
        rla
        cp c
        jr c,.n
        sub c
        inc l
.n:     djnz .l
        ret

; ---- keyboard ------------------------------------------------------------------------------------
getkey:                     ; A = a key if one is waiting, else 0 (BDOS direct console I/O)
        push bc
        push de
        push hl
        ld c,6
        ld e,0FFh
        call 5
        pop hl
        pop de
        pop bc
        ret

waitkey:                    ; wait for a key; A = key
        call getkey
        or a
        jr z,waitkey
        ret

; ---- timing ----------------------------------------------------------------------------------------
; Frames (50 Hz) are counted by CTC channel 3, which the 480Z clocks with the field-blanking signal:
; as a counter with no interrupt it counts down once a frame. tick adds what it has counted since
; the last call to frames; call it at least every few seconds, and before reading frames.
CTC3    equ 23h

timer_init:
        ld a,57h            ; counter, no interrupt, rising edge, constant follows, reset
        out (CTC3),a
        xor a               ; 256
        out (CTC3),a
        in a,(CTC3)
        ld (last_ctc),a
        ret

timer_stop:
        ld a,03h            ; reset, as CP/M left it
        out (CTC3),a
        ret

tick:                       ; keeps BC, DE
        push bc
        in a,(CTC3)
        ld b,a
        ld a,(last_ctc)
        sub b               ; it counts down
        ld c,a
        ld a,b
        ld (last_ctc),a
        ld hl,(frames)
        ld a,l
        add a,c
        ld l,a
        jr nc,.n
        inc h
.n:     ld (frames),hl
        pop bc
        ret

zero_frames:                ; start timing from now
        call tick
        ld hl,0
        ld (frames),hl
        ret

vsync:                      ; wait for the start of the next frame blank
.a:     in a,(STATUS)
        and 2
        jr nz,.a
.b:     in a,(STATUS)
        and 2
        jr z,.b
        ret

; ---- HRG -------------------------------------------------------------------------------------------
hrg_mode_set:               ; A = mode
        ld (hrg_mode),a
        out (HRG_CTL),a
        ret

hrg_open:
        ld a,(hrg_mode)
        and 0BFh
        out (HRG_CTL),a
        ret

hrg_close:
        ld a,(hrg_mode)
        out (HRG_CTL),a
        ret

; Clear all 192 rows to 0 with the memory open (call it while the palette is black).
hrg_clear:
        call hrg_open
        ld d,0
.r:     ld a,d
        out (HRG_Y),a
        ld e,0
.c:     ld a,e
        out (HRG_X),a
        xor a
        out (HRG_DAT),a
        inc e
        ld a,e
        cp 80
        jr nz,.c
        inc d
        ld a,d
        cp 192
        jr nz,.r
        jp hrg_close

; Palette: HL -> 16 colour numbers (0 black 1 blue 2 red 3 magenta 4 green 5 cyan 6 yellow 7 white).
; Written in a frame blank, the ROM's way: colour (inverted) to 38h, the entry to 3Ah with bit 7 pulsed.
set_palette:
        push hl
        call vsync
        pop hl
        ld c,0
.l:     ld a,(hl)
        inc hl
        push hl
        and 7
        ld e,a
        ld d,0
        ld hl,coltab
        add hl,de
        ld a,(hl)
        cpl
        out (HRG_Y),a
        ld a,c
        out (HRG_CTL),a
        or 80h
        out (HRG_CTL),a
        and 7Fh
        out (HRG_CTL),a
        pop hl
        inc c
        ld a,c
        cp 16
        jr nz,.l
        jp hrg_close

coltab: db 00h,10h,40h,50h,80h,90h,0C0h,0D0h
pal_black: ds 16,0

; ---- the write queue -------------------------------------------------------------------------------
QMAX    equ 200

qput:                       ; queue a write: D = HRG row, E = column, A = byte. Keeps BC, DE, IX.
        push hl
        ld hl,(q_end)
        ld (hl),d
        inc hl
        ld (hl),e
        inc hl
        ld (hl),a
        inc hl
        ld (q_end),hl
        ld hl,q_count
        inc (hl)
        ld a,(hl)
        pop hl
        cp QMAX
        ret c
        ; fall through: full, send it

qflush:                     ; send the whole queue, a frame blank at a time
        push bc
        push de
        push hl
        ld hl,queue
.blank: ld de,(q_end)
        or a
        push hl
        sbc hl,de
        pop hl
        jr nc,.done
        push hl
        call vsync
        call hrg_open
        pop hl
.l:     in a,(STATUS)       ; while the blank lasts
        and 2
        jr z,.end
        ld de,(q_end)
        or a
        push hl
        sbc hl,de
        pop hl
        jr nc,.end
        ld a,(hl)
        out (HRG_Y),a
        inc hl
        ld a,(hl)
        out (HRG_X),a
        inc hl
        ld a,(hl)
        out (HRG_DAT),a
        inc hl
        jr .l
.end:   push hl
        call hrg_close
        pop hl
        jr .blank
.done:  ld hl,queue
        ld (q_end),hl
        xor a
        ld (q_count),a
        pop hl
        pop de
        pop bc
        ret

; ---- variables ------------------------------------------------------------------------------------
cursor:     dw 0            ; row (low), column (high): as B, C for OUT (C)
lead:       db 0
num32:      ds 4
frames:     dw 0
last_ctc:   db 0
hrg_mode:   db MODE_OFF
q_end:      dw queue
q_count:    db 0
