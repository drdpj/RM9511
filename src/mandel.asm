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
; Mandelbrot, three ways: the same 80 x 48 picture of the whole set (cells of 2 x 2 pixels in HRG
; medium resolution, 16 colours), the same c values (tools/gen.py) and the same escape test
; (|x| >= 2 or |y| >= 2), up to MB_MAXIT iterations:
;   1. the AM9511 in floating point (FMUL, FADD, FSUB on 32-bit floats)
;   2. the AM9511 in 16-bit fixed point (4.12 numbers, SMUU, SADD, SSUB)
;   3. the Z80 alone, in the same fixed point, with a shift-and-add multiply
;
; Fixed-point trick: for x and y in 4.12 (x * 4096), multiplying (4x) by (4y) gives a 32-bit product
; whose top half is x*y in 4.12 again, which is what SMUU (the upper half of a 16 x 16 multiply)
; returns. The escape test keeps |x|, |y| < 2, so 4x and 4y fit in 16 bits.
; ---------------------------------------------------------------------------------------------

MB_MAXIT equ 24

pal_mandel: db 0, 1,1,5,5,7,7,6,6,2,2,3,3,1,4,5     ; 0 = inside the set (black)
enc2_tab:   db 00h,05h,0Ah,0Fh,50h,55h,5Ah,5Fh,0A0h,0A5h,0AAh,0AFh,0F0h,0F5h,0FAh,0FFh

page_mandel:
        ld hl,0
        ld (mb_time+0),hl
        ld (mb_time+2),hl
        ld (mb_time+4),hl
        xor a
        ld (mb_method),a
.m:     call mb_render
        ld bc,256*0+23
        call at
        ld hl,msg_mnext
        call puts
.k:     call waitkey
        cp 1Bh
        jp z,quit
        cp ' '
        jr z,.n
        cp 0Dh
        jr nz,.k
.n:     ld hl,mb_method
        inc (hl)
        ld a,(hl)
        cp 3
        jr c,.m
        jp mb_summary

msg_mnext:  db " SPACE: next method    ESC: back to CP/M ",0

; Draw the picture with method mb_method (0, 1, 2), timing it.
mb_render:
        call cls
        ld hl,pal_black
        call set_palette
        ld a,MODE_MED
        call hrg_mode_set
        call hrg_clear
        ld hl,pal_mandel
        call set_palette
        ld a,(mb_method)    ; the method's description on rows 20-21
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_names
        add hl,de
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ld bc,256*0+20
        call at
        call puts
        call zero_frames
        ld hl,0
        ld (mb_its),hl
        ld (mb_its+2),hl
        xor a
        ld (mb_r),a
.row:   xor a
        ld (mb_c),a
.cell:  call mb_cell        ; A = iterations (MB_MAXIT = inside)
        cp MB_MAXIT
        ld b,0
        jr nc,.col
.m15:   cp 15
        jr c,.cc
        sub 15
        jr .m15
.cc:    inc a
        ld b,a
.col:   ld a,b              ; draw: rows 4r and 4r+2 of page 0, column c
        ld e,a
        ld d,0
        ld hl,enc2_tab
        add hl,de
        ld b,(hl)
        ld a,(mb_r)
        add a,a
        add a,a
        ld d,a
        ld a,(mb_c)
        ld e,a
        ld a,b
        call qput
        inc d
        inc d
        ld a,b
        call qput
        ld hl,mb_c
        inc (hl)
        ld a,(hl)
        cp MB_W
        jr c,.cell
        call qflush
        call mb_progress
        call getkey         ; ESC stops the drawing
        cp 1Bh
        jp z,quit
        ld hl,mb_r
        inc (hl)
        ld a,(hl)
        cp MB_H
        jr c,.row
        ; keep the time for the summary
        ld a,(mb_method)
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_time
        add hl,de
        push hl
        call tick
        pop hl
        ld de,(frames)
        ld (hl),e
        inc hl
        ld (hl),d
        ld a,(mb_method)    ; and the iteration count
        add a,a
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_itsave
        add hl,de
        ex de,hl
        ld hl,mb_its
        ld bc,4
        ldir
        jp mb_progress

mb_progress:                ; row 22: rows done, time, iterations, rate
        ld bc,256*0+22
        call at
        ld a,(mb_r)
        ld l,a
        ld h,0
        call print_u16
        ld hl,msg_mrows
        call puts
        call tick
        ld hl,(frames)
        ld c,5
        call div16_8
        call print_tenths
        ld hl,msg_ms
        call puts
        ld hl,mb_its
        call print_s32
        ld hl,msg_mits
        jp puts

msg_mrows:  db " rows of 48 in ",0
msg_ms:     db " s,  iterations: ",0
msg_mits:   db "      ",0

mb_names:   dw mn_float, mn_fixed, mn_z80
mn_float:   db "1. AM9511 FLOATING POINT: z = z^2 + c with FMUL, FSUB and FADD on 32-bit floats",0
mn_fixed:   db "2. AM9511 16-BIT FIXED POINT: 4.12 numbers, SMUU (top half of 4x times 4y), SADD",0
mn_z80:     db "3. THE Z80 ALONE: the same 4.12 fixed point, with a shift-and-add multiply",0

; One cell (mb_c, mb_r) by the current method; A = iterations.
mb_cell:
        ld a,(mb_method)
        or a
        jp z,cell_float
        dec a
        jp z,cell_fixed
        jp cell_z80

count_it:                   ; one more iteration (32-bit), and keep the frame count going
        ld hl,(mb_its)
        inc hl
        ld (mb_its),hl
        ld a,h
        or l
        jr nz,.t
        ld hl,(mb_its+2)
        inc hl
        ld (mb_its+2),hl
.t:     jp tick

; ---- 1. floating point on the chip -------------------------------------------------------------------
WAITAPU macro
        in a,(APU_C)        ; 2 bytes
        rla                 ; 1
        jr c,$-3            ; back to the IN
        endm
PUSHF   macro var
        WAITAPU
        ld hl,var
        outi
        outi
        outi
        outi
        endm
PUSHS   macro var
        WAITAPU
        ld hl,var
        outi
        outi
        endm
CMD     macro cmdcode
        WAITAPU
        ld a,cmdcode
        out (APU_C),a
        endm

cell_float:
        ld a,(mb_c)         ; c and z from the tables (index c * 4 needs 16 bits)
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        ld de,mb_cxf
        add hl,de
        ld de,mf_cx
        ld bc,4
        ldir
        ld a,(mb_r)
        add a,a
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_cyf
        add hl,de
        ld de,mf_cy
        ld bc,4
        ldir
        ld hl,mf_cx
        ld de,mf_x
        ld bc,8
        ldir
        ld b,1
.it:    ld a,(mf_x+3)       ; escaped? (exponent 2 or more: |v| >= 2)
        call big_exp
        jp c,.out
        ld a,(mf_y+3)
        call big_exp
        jp c,.out
        ld a,b
        cp MB_MAXIT
        ret nc
        push bc
        ld c,APU_D
        PUSHF mf_x
        CMD C_PTOF
        CMD C_FMUL          ; x^2
        PUSHF mf_y
        CMD C_PTOF
        CMD C_FMUL          ; x^2  y^2
        CMD C_FSUB          ; x^2 - y^2
        PUSHF mf_cx
        CMD C_FADD          ; x'
        PUSHF mf_x
        PUSHF mf_y
        CMD C_FMUL          ; x'  xy
        CMD C_PTOF
        CMD C_FADD          ; x'  2xy
        PUSHF mf_cy
        CMD C_FADD          ; x'  y'
        WAITAPU
        ld hl,mf_y+3
        ind
        ind
        ind
        ind
        ld hl,mf_x+3
        ind
        ind
        ind
        ind
        call count_it
        pop bc
        inc b
        jp .it
.out:   ld a,b
        ret

big_exp:                    ; A = sign/exponent byte: carry set if the value is 2 or more
        and 7Fh
        cp 40h
        jr nc,.small        ; negative exponent
        cp 2
        ccf
        ret
.small: or a
        ret

; ---- 2. fixed point on the chip --------------------------------------------------------------------
cell_fixed:
        call fixed_c
        ; fall through
fixed_iter:                 ; iterate from z = c (mi_cx, mi_cy, mi_x, mi_y set) up to fx_maxit; A = n
        ld b,1
.it:    ld hl,(mi_x)
        call big_fixed
        jp c,.out
        ld hl,(mi_y)
        call big_fixed
        jp c,.out
        ld a,(fx_maxit)
        ld c,a
        ld a,b
        cp c
        ret nc
        push bc
        ld hl,(mi_x)        ; 4x, 4y
        add hl,hl
        add hl,hl
        ld (mi_x4),hl
        ld hl,(mi_y)
        add hl,hl
        add hl,hl
        ld (mi_y4),hl
        ld c,APU_D
        PUSHS mi_x4
        PUSHS mi_x4
        CMD C_SMUU          ; x^2
        PUSHS mi_y4
        PUSHS mi_y4
        CMD C_SMUU          ; x^2  y^2
        CMD C_SSUB          ; x^2 - y^2
        PUSHS mi_cx
        CMD C_SADD          ; x'
        PUSHS mi_x4
        PUSHS mi_y4
        CMD C_SMUU          ; x'  xy
        CMD C_PTOS
        CMD C_SADD          ; x'  2xy
        PUSHS mi_cy
        CMD C_SADD          ; x'  y'
        WAITAPU
        ld hl,mi_y+1
        ind
        ind
        ld hl,mi_x+1
        ind
        ind
        call count_it
        pop bc
        inc b
        jp .it
.out:   ld a,b
        ret

fixed_c:                    ; mi_cx, mi_cy from the tables; z = c
        ld a,(mb_c)
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_cxi
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (mi_cx),de
        ld (mi_x),de
        ld a,(mb_r)
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_cyi
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (mi_cy),de
        ld (mi_y),de
        ret

big_fixed:                  ; HL = 4.12 value: carry set if |v| >= 2 (8192)
        ld a,h
        bit 7,a
        jr z,.p
        cpl                 ; (close enough for -8192 exactly)
.p:     cp 20h
        ccf
        ret

; ---- 3. the Z80 alone ----------------------------------------------------------------------------------
cell_z80:
        call fixed_c
        ld b,1
.it:    ld hl,(mi_x)
        call big_fixed
        jr c,.out
        ld hl,(mi_y)
        call big_fixed
        jr c,.out
        ld a,b
        cp MB_MAXIT
        ret nc
        push bc
        ld hl,(mi_x)
        add hl,hl
        add hl,hl
        ld (mi_x4),hl
        ld hl,(mi_y)
        add hl,hl
        add hl,hl
        ld (mi_y4),hl
        ld de,(mi_x4)       ; x^2
        ld bc,(mi_x4)
        call smul_hi
        ld (mi_xx),hl
        ld de,(mi_y4)       ; y^2
        ld bc,(mi_y4)
        call smul_hi
        ld (mi_yy),hl
        ld de,(mi_x4)       ; xy
        ld bc,(mi_y4)
        call smul_hi
        add hl,hl           ; 2xy + cy
        ld de,(mi_cy)
        add hl,de
        ld (mi_y),hl
        ld hl,(mi_xx)       ; x^2 - y^2 + cx
        ld de,(mi_yy)
        or a
        sbc hl,de
        ld de,(mi_cx)
        add hl,de
        ld (mi_x),hl
        call count_it
        pop bc
        inc b
        jr .it
.out:   ld a,b
        ret

; HL = top half of the signed 16 x 16 product DE * BC (what SMUU gives).
smul_hi:
        ld a,d
        xor b
        push af             ; the sign of the result
        bit 7,d
        jr z,.d
        xor a
        sub e
        ld e,a
        sbc a,a
        sub d
        ld d,a
.d:     bit 7,b
        jr z,.b
        xor a
        sub c
        ld c,a
        sbc a,a
        sub b
        ld b,a
.b:     call mul16          ; DEHL = DE * BC
        pop af
        ex de,hl            ; HL = top half, DE = bottom
        ret p
        ld a,d              ; negate the 32-bit result, keep its top half
        or e
        jr nz,.nb           ; bottom half not zero: the top half is just complemented
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        ret
.nb:    ld a,l
        cpl
        ld l,a
        ld a,h
        cpl
        ld h,a
        ret

; ---- summary ------------------------------------------------------------------------------------------
mb_summary:
        ld hl,t_msum
        call header
        ld hl,msum_text
.l:     ld a,(hl)
        cp 0FFh
        jr z,.t
        ld c,a
        inc hl
        ld b,(hl)
        inc hl
        call at
        call puts
        jr .l
.t:     ld c,0              ; method
.m:     push bc
        ld a,c
        add a,a
        add a,7
        ld c,a
        ld b,40
        call at
        pop bc
        push bc
        ld a,c              ; seconds
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_time
        add hl,de
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        ld (sum_fr),hl
        ld c,5
        call div16_8
        call print_tenths
        ld hl,msg_s
        call puts
        pop bc
        push bc
        ld a,c              ; iterations a second = iterations * 50 / frames, on the chip
        add a,a
        add a,a
        ld e,a
        ld d,0
        ld hl,mb_itsave
        add hl,de
        ld b,4
        call apu_push
        ld a,1Ch            ; FLTD
        call apu_cmd
        ld hl,f_fifty
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,sum_fr
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld a,C_FDIV
        call apu_cmd
        ld a,1Eh            ; FIXD
        call apu_cmd
        ld hl,res
        ld b,4
        call apu_pop
        ld a,58
        call tab
        ld hl,res
        call print_s32
        pop bc
        inc c
        ld a,c
        cp 3
        jp c,.m
        call next_page
        jp page_mandel_hi

t_msum:     db "MANDELBROT: THE THREE WAYS COMPARED",0
msg_s:      db " s",0
f_fifty:    db 0,0,0C8h,06h     ; 50.0
msum_text:
        db 4,40,"TIME",0
        db 4,58,"ITERATIONS A SECOND",0
        db 7,2,"AM9511, 32-bit floating point",0
        db 9,2,"AM9511, 16-bit fixed point",0
        db 11,2,"Z80 alone, 16-bit fixed point",0
        db 14,2,"The chip's floats take the Z80 out of the arithmetic, but every number",0
        db 15,2,"still has to be pushed and popped a byte at a time. In 16-bit fixed point",0
        db 16,2,"the chip multiplies in about 90 of its clocks against several hundred Z80",0
        db 17,2,"T-states. The floats buy range and precision: a deep zoom needs them.",0
        db 0FFh

; ---- variables ------------------------------------------------------------------------------------------
mb_method:  db 0
fx_maxit:   db MB_MAXIT
mb_r:       db 0
mb_c:       db 0
mb_its:     ds 4
mb_time:    ds 6
mb_itsave:  ds 12
sum_fr:     dw 0
mf_cx:      ds 4            ; mf_cx, mf_cy, mf_x, mf_y in this order (copied together)
mf_cy:      ds 4
mf_x:       ds 4
mf_y:       ds 4
mi_cx:      dw 0
mi_cy:      dw 0
mi_x:       dw 0
mi_y:       dw 0
mi_x4:      dw 0
mi_y4:      dw 0
mi_xx:      dw 0
mi_yy:      dw 0

; =============================================================================================
; High resolution: 640 x 192, one bit a pixel (HRG extra-high resolution), by the chip in 16-bit
; fixed point. White: inside the set, or an odd escape count of 5 or more (contour bands). The top
; half is computed and mirrored into the bottom; columns known to be inside the main cardioid or the
; period-2 bulb (tools/gen.py) are filled without iterating.
; =============================================================================================
MODE_XHIGH  equ 47h         ; the ROM's value for 640 x 192
HI_MAXIT    equ 40

page_mandel_hi:
        call cls
        ld a,MODE_XHIGH
        call hrg_mode_set
        call hrg_clear
        ld bc,256*0+20
        call at
        ld hl,msg_hi1
        call puts
        ld bc,256*0+21
        call at
        ld hl,msg_hi2
        call puts
        ld a,HI_MAXIT
        ld (fx_maxit),a
        call zero_frames
        ld hl,0
        ld (mb_its),hl
        ld (mb_its+2),hl
        xor a
        ld (mb_r),a
.row:   ld a,(mb_r)         ; cy for the row, and its inside intervals
        add a,a
        ld e,a
        ld d,0
        ld hl,mbh_cy
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (mi_cy),de
        ld a,(mb_r)
        ld l,a
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        ld de,mbh_in
        add hl,de
        ld de,hi_in
        ld bc,8
        ldir
        ld hl,0
        ld (hi_px),hl
        xor a
        ld (mb_c),a         ; byte column
.byte:  ld b,8
        ld c,0              ; the byte being built
.bit:   push bc
        call hi_pixel       ; carry = white
        pop bc
        rl c
        ld hl,(hi_px)
        inc hl
        ld (hi_px),hl
        djnz .bit
        ld a,(mb_r)         ; write it to row r and its mirror 191 - r
        ld d,a
        ld a,(mb_c)
        ld e,a
        ld a,c
        call qput
        ld a,191
        sub d
        ld d,a
        ld a,c
        call qput
        ld hl,mb_c
        inc (hl)
        ld a,(hl)
        cp 80
        jr c,.byte
        call qflush
        ld bc,256*0+22
        call at
        ld a,(mb_r)
        inc a
        add a,a
        ld l,a
        ld h,0
        call print_u16
        ld hl,msg_hirows
        call puts
        call tick
        ld hl,(frames)
        ld c,5
        call div16_8
        call print_tenths
        ld hl,msg_ms
        call puts
        ld hl,mb_its
        call print_s32
        call getkey
        cp 1Bh
        jp z,quit
        ld hl,mb_r
        inc (hl)
        ld a,(hl)
        cp 96
        jp c,.row
        ld a,MB_MAXIT
        ld (fx_maxit),a
        jp next_page

; Carry set if pixel hi_px of this row is white.
hi_pixel:
        ld de,(hi_px)
        ld hl,(hi_in)       ; inside the cardioid?
        ld bc,(hi_in+2)
        call within
        ret c
        ld de,(hi_px)
        ld hl,(hi_in+4)     ; or the bulb?
        ld bc,(hi_in+6)
        call within
        ret c
        ld hl,(hi_px)       ; no: iterate
        add hl,hl
        ld de,mbh_cx
        add hl,de
        ld e,(hl)
        inc hl
        ld d,(hl)
        ld (mi_cx),de
        ld (mi_x),de
        ld de,(mi_cy)
        ld (mi_y),de
        call fixed_iter
        cp HI_MAXIT
        ccf
        ret c               ; inside
        cp 5
        ccf
        ret nc              ; escaped at once: black
        rra                 ; odd counts white
        ret

within:                     ; carry set if HL <= DE <= BC (HL = FFFFh: an empty interval)
        ex de,hl            ; HL = px, DE = first
        or a
        sbc hl,de
        jr c,.no            ; px < first
        add hl,de
        ex de,hl            ; DE = px
        ld h,b
        ld l,c              ; HL = last
        or a
        sbc hl,de           ; borrow if px > last
        ccf
        ret
.no:    or a
        ret

msg_hi1:    db "640 x 192, one bit a pixel: the AM9511, 16-bit fixed point, 40 iterations.",0
msg_hi2:    db "Top half computed and mirrored; the cardioid and bulb come from a table.",0
msg_hirows: db " rows of 192 in ",0

hi_px:      dw 0
hi_in:      ds 8
