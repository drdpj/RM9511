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
; Floating point on the Z80 alone, for comparison with the AM9511: the chip's own 32-bit format
; (24-bit mantissa 0.5 <= m < 1, sign and 7-bit exponent), so the same programs and constants work.
; A straightforward library: shift-and-add multiply, restoring divide, polynomials for the functions.
;
; Working form: 5 bytes - mantissa (low, mid, high), exponent (signed), sign (00h or 80h).
; FA and FB are the accumulators; results go to FA.
; ---------------------------------------------------------------------------------------------

; unpack the float at HL into the 5 bytes at DE
unpack:
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)           ; sign and exponent
        ld c,a
        and 7Fh
        bit 6,a             ; sign-extend 7 bits
        jr z,.p
        or 80h
.p:     ld (de),a
        inc de
        ld a,c
        and 80h
        ld (de),a
        ret

; pack the 5 bytes at DE into the float at HL (zero if the mantissa is)
pack:
        ex de,hl
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        ld a,(hl)
        ld (de),a
        inc hl
        inc de
        bit 7,a
        jr z,.zero
        ld a,(hl)           ; exponent: clamp to -64..63
        inc hl
        bit 7,a
        jr nz,.neg
        cp 64
        jr c,.ok
        ld a,63
        jr .ok
.neg:   cp -64
        jr nc,.ok
.zero:  dec de              ; too small or zero: all zero
        dec de
        dec de
        xor a
        ld (de),a
        inc de
        ld (de),a
        inc de
        ld (de),a
        inc de
        ld (de),a
        ret
.ok:    and 7Fh
        or (hl)             ; sign
        ld (de),a
        ret

FA_M equ 0
FA_E equ 3
FA_S equ 4

fa:     ds 5
fb:     ds 5
ft:     ds 5

; ---- FA = FA * FB ----------------------------------------------------------------------------------
s_mul:
        ld a,(fa+2)
        and 80h
        ret z               ; 0 * anything
        ld a,(fb+2)
        bit 7,a
        jp z,fa_zero
        ld a,(fa+FA_S)
        ld hl,fb+FA_S
        xor (hl)
        ld (fa+FA_S),a
        ld a,(fa+FA_E)
        ld hl,fb+FA_E
        add a,(hl)
        ld (fa+FA_E),a
        push ix             ; (the graph code keeps its descriptor in IX)
        ld ix,fa
        ld de,(fa)          ; E = m0, D = m1, (IX+2) = m2: the multiplicand
        ld c,0              ; product (top 24 bits) in C:H:L
        ld hl,0
        ld a,(fb+0)
        ld b,a
        call .byte
        ld a,(fb+1)
        ld b,a
        call .byte
        ld a,(fb+2)
        ld b,a
        call .byte
        bit 7,c             ; 0.25 <= product < 1: normalise once at most
        jr nz,.st
        add hl,hl
        rl c
        ld a,(fa+FA_E)
        dec a
        ld (fa+FA_E),a
.st:    ld (fa),hl
        ld a,c
        ld (fa+2),a
        pop ix
        ret
.byte:  rept 8
        srl b
        jr nc,$+13          ; no add: carry is clear for the shift
        ld a,l
        add a,e
        ld l,a
        ld a,h
        adc a,d
        ld h,a
        ld a,c
        adc a,(ix+2)
        ld c,a
        rr c
        rr h
        rr l
        endr
        ret

fa_zero:
        xor a
        ld (fa+0),a
        ld (fa+1),a
        ld (fa+2),a
        ld (fa+FA_E),a
        ld (fa+FA_S),a
        ret

; ---- FA = FA / FB ----------------------------------------------------------------------------------
s_div:
        ld a,(fb+2)
        bit 7,a
        jr nz,.nz
        ld a,10h            ; divide by zero
        ld (s_err),a
        ret
.nz:    ld a,(fa+2)
        bit 7,a
        ret z               ; 0 / x
        ld a,(fa+FA_S)
        ld hl,fb+FA_S
        xor (hl)
        ld (fa+FA_S),a
        ld a,(fa+FA_E)
        ld hl,fb+FA_E
        sub (hl)
        ld (fa+FA_E),a
        ; remainder r = ma in C:H:L (with a 25th bit in carry while shifting), divisor in B:D:E
        ld hl,(fa)
        ld a,(fa+2)
        ld c,a
        ld de,(fb)
        ld a,(fb+2)
        ld b,a
        ; if ma >= mb the quotient is >= 1: halve the remainder first and add one to the exponent
        ld a,c
        cp b
        jr nz,.cmp
        ld a,h
        cp d
        jr nz,.cmp
        ld a,l
        cp e
.cmp:   jr c,.small
        srl c
        rr h
        rr l
        ld a,(fa+FA_E)
        inc a
        ld (fa+FA_E),a
.small: xor a
        ld (q0),a
        ld (q1),a
        ld (q2),a
        ld a,24
.bit:   push af
        add hl,hl           ; r <<= 1
        rl c
        jr c,.sub           ; r >= 2^24 > mb: subtract for sure
        ld a,c              ; r >= mb ?
        cp b
        jr nz,.c2
        ld a,h
        cp d
        jr nz,.c2
        ld a,l
        cp e
.c2:    jr c,.zero
.sub:   or a
        sbc hl,de
        ld a,c
        sbc a,b
        ld c,a
        scf
        jr .q
.zero:  or a
.q:     ld a,(q0)           ; q = q << 1 | bit
        rla
        ld (q0),a
        ld a,(q1)
        rla
        ld (q1),a
        ld a,(q2)
        rla
        ld (q2),a
        pop af
        dec a
        jr nz,.bit
        ld hl,(q0)
        ld (fa),hl
        ld a,(q2)
        ld (fa+2),a
        ret
q0:     db 0
q1:     db 0
q2:     db 0

; ---- FA = FA + FB (s_sub: FA - FB) ---------------------------------------------------------------
s_sub:
        ld a,(fb+FA_S)
        xor 80h
        ld (fb+FA_S),a
s_add:
        ld a,(fb+2)
        bit 7,a
        ret z               ; + 0
        ld a,(fa+2)
        bit 7,a
        jr nz,.both
        ld hl,fb            ; 0 + b
        ld de,fa
        ld bc,5
        ldir
        ret
.both:  ld a,(fa+FA_E)      ; make FA the one with the larger exponent
        ld hl,fb+FA_E
        sub (hl)
        jp po,.nov
        xor 80h             ; (signed compare)
.nov:   bit 7,a
        jr z,.order
        call swap_ab
.order: ld a,(fa+FA_E)
        ld hl,fb+FA_E
        sub (hl)            ; d = ea - eb >= 0
        cp 25
        ret nc              ; b is too small to matter
        ld hl,(fb)          ; b's mantissa, shifted right d places, in C:H:L
        ld c,a
        ld a,(fb+2)
        ld b,c
        ld c,a
        inc b
        jr .shf
.sh:    srl c
        rr h
        rr l
.shf:   djnz .sh
        ld a,(fa+FA_S)
        ld de,fb+FA_S
        ex de,hl
        cp (hl)
        ex de,hl
        jr nz,.diff
        ; same sign: add, and if it carries, shift right and add one to the exponent
        ld de,(fa)
        add hl,de
        ld a,(fa+2)
        adc a,c
        ld c,a
        jr nc,.st
        rr c
        rr h
        rr l
        ld a,(fa+FA_E)
        inc a
        ld (fa+FA_E),a
        jr .st
.diff:  ; different signs: a - b, then make it positive and normalise
        ex de,hl            ; DE = b low
        ld hl,(fa)
        or a
        sbc hl,de
        ld a,(fa+2)
        sbc a,c
        ld c,a
        jr nc,.pos
        ld a,l              ; negative: negate C:H:L and take b's sign
        cpl
        ld l,a
        ld a,h
        cpl
        ld h,a
        ld a,c
        cpl
        ld c,a
        inc hl
        ld a,h
        or l
        jr nz,.ni
        inc c
.ni:    ld a,(fa+FA_S)
        xor 80h
        ld (fa+FA_S),a
.pos:   ld a,c
        or h
        or l
        jp z,fa_zero
.norm:  bit 7,c
        jr nz,.st
        add hl,hl
        rl c
        ld a,(fa+FA_E)
        dec a
        ld (fa+FA_E),a
        jr .norm
.st:    ld (fa),hl
        ld a,c
        ld (fa+2),a
        ret

swap_ab:
        ld b,5
        ld hl,fa
        ld de,fb
.l:     ld a,(de)
        ld c,(hl)
        ld (hl),a
        ld a,c
        ld (de),a
        inc hl
        inc de
        djnz .l
        ret

; ---- conversions -----------------------------------------------------------------------------------
s_flts:                     ; FA = HL (signed 16-bit)
        xor a
        ld (fa+FA_S),a
        bit 7,h
        jr z,.p
        ld a,80h
        ld (fa+FA_S),a
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
.p:     ld a,h
        or l
        jp z,fa_zero
        ld a,16
        ld (fa+FA_E),a
        ld c,h              ; mantissa = HL << 8
        ld h,l
        ld l,0
.n:     bit 7,c
        jr nz,.d
        add hl,hl
        rl c
        ld a,(fa+FA_E)
        dec a
        ld (fa+FA_E),a
        jr .n
.d:     ld (fa),hl
        ld a,c
        ld (fa+2),a
        ret

s_fixs:                     ; HL = FA truncated to 16-bit (error if it doesn't fit)
        ld a,(fa+2)
        bit 7,a
        jr z,.z
        ld a,(fa+FA_E)
        bit 7,a
        jr nz,.z            ; |x| < 0.5
        or a
        jr z,.z
        cp 16
        jr c,.ok
        ld a,02h            ; overflow
        ld (s_err),a
        ld hl,7FFFh
        ret
.ok:    ld b,a              ; value = m >> (24 - e)
        ld a,(fa+2)
        ld h,a
        ld a,(fa+1)
        ld l,a
        ld a,16
        sub b
        jr z,.sg
        ld b,a
.sh:    srl h
        rr l
        djnz .sh
.sg:    ld a,(fa+FA_S)
        or a
        ret z
        xor a
        sub l
        ld l,a
        sbc a,a
        sub h
        ld h,a
        ret
.z:     ld hl,0
        ret

; ---- helpers for the functions: FA = FA op constant/temp -------------------------------------------
ld_fb:                      ; FB = the float at HL
        ld de,fb
        jp unpack
ld_fa:
        ld de,fa
        jp unpack
st_fa:                      ; the float at HL = FA
        ld de,fa
        jp pack
mul_c:                      ; FA *= float at HL
        call ld_fb
        jp s_mul
add_c:
        call ld_fb
        jp s_add
div_c:
        call ld_fb
        jp s_div

; Horner: FA = ((c0 * t + c1) * t + c2) ... with t the float at (poly_t), coefficients from HL, B of them
horner:
        push bc
        push hl
        call ld_fa
        pop hl
        pop bc
        inc hl
        inc hl
        inc hl
        inc hl
        dec b
.l:     push bc
        push hl
        ld hl,poly_t
        call mul_c
        pop hl
        push hl
        call add_c
        pop hl
        inc hl
        inc hl
        inc hl
        inc hl
        pop bc
        djnz .l
        ret
poly_t: ds 4

; ---- SIN, COS, TAN ---------------------------------------------------------------------------------
; Quadrant n = round(x * 2/pi); r = x - n pi/2 (|r| <= pi/4); then +-sin r or +-cos r by polynomial.
s_cos:
        ld hl,sc_halfpi
        call add_c
s_sin:
        ld hl,sw_x
        call st_fa
        ld hl,sc_2pi_inv    ; n = round(x * 2/pi)
        call mul_c
        ld hl,sc_half
        ld a,(fa+FA_S)
        or a
        jr z,.r
        ld hl,sc_mhalf
.r:     call add_c
        call s_fixs
        ld (sw_n),hl
        call s_flts         ; r = x - n * pi/2
        ld hl,sc_halfpi
        call mul_c
        ld hl,sw_t
        call st_fa
        ld hl,sw_x
        call ld_fa
        ld hl,sw_t
        call ld_fb
        call s_sub
        ld hl,sw_r
        call st_fa
        ld hl,sw_r          ; t = r * r
        call ld_fb
        call s_mul
        ld hl,poly_t
        call st_fa
        ld a,(sw_n)
        bit 0,a
        jr nz,.cos
        ld hl,sin_poly      ; sin r = r * P(r^2)
        ld b,4
        call horner
        ld hl,sw_r
        call mul_c
        jr .sign
.cos:   ld hl,cos_poly
        ld b,5
        call horner
.sign:  ld a,(sw_n)         ; quadrants 2 and 3 are negative
        bit 1,a
        ret z
        ld a,(fa+FA_S)
        xor 80h
        ld (fa+FA_S),a
        ret

s_tan:
        ld hl,sw_a
        call st_fa
        call s_cos
        ld hl,sw_c
        call st_fa
        ld hl,sw_a
        call ld_fa
        call s_sin
        ld hl,sw_c
        jp div_c

; ---- SQRT --------------------------------------------------------------------------------------------
; x = m 2^e; make e even (m in [0.25, 1)), y = 0.41731 + 0.59016 m, two Newton steps, then 2^(e/2).
s_sqrt:
        ld a,(fa+2)
        bit 7,a
        ret z
        ld a,(fa+FA_S)
        or a
        jr z,.p
        ld a,08h            ; negative argument
        ld (s_err),a
        xor a
        ld (fa+FA_S),a
.p:     ld a,(fa+FA_E)
        ld b,a
        xor a
        ld (fa+FA_E),a      ; FA = m
        bit 0,b
        jr z,.ev
        inc b               ; odd: m / 2, e + 1
        ld a,-1
        ld (fa+FA_E),a
.ev:    sra b
        ld a,b
        ld (sq_e),a
        ld hl,sq_m
        call st_fa
        ld hl,sq_k1         ; y = k1 m + k0
        call mul_c
        ld hl,sq_k0
        call add_c
        ld b,3              ; three Newton steps
.nw:    push bc
        ld hl,sq_y
        call st_fa
        ld hl,sq_m          ; y = (y + m / y) / 2
        call ld_fa
        ld hl,sq_y
        call div_c
        ld hl,sq_y
        call add_c
        ld a,(fa+FA_E)
        dec a
        ld (fa+FA_E),a
        pop bc
        djnz .nw
        ld a,(sq_e)
        ld b,a
        ld a,(fa+FA_E)
        add a,b
        ld (fa+FA_E),a
        ret

; ---- LN ----------------------------------------------------------------------------------------------
; x = m 2^e with m in [0.707, 1.414); z = (m-1)/(m+1); ln x = e ln 2 + 2z (1 + z^2/3 + z^4/5 + z^6/7)
s_ln:
        ld a,(fa+2)
        bit 7,a
        jr z,.bad
        ld a,(fa+FA_S)
        or a
        jr z,.ok
.bad:   ld a,08h
        ld (s_err),a
        jp fa_zero
.ok:    ld a,(fa+FA_E)
        ld (ln_e),a
        xor a
        ld (fa+FA_E),a      ; m in [0.5, 1)
        ld a,(fa+2)         ; m < 0.7071 (B5h)? double it
        cp 0B5h
        jr nc,.m
        ld a,1
        ld (fa+FA_E),a
        ld hl,ln_e
        dec (hl)
.m:     ld hl,ln_m
        call st_fa
        ld hl,sc_one        ; z = (m - 1) / (m + 1)
        call add_c
        ld hl,ln_d
        call st_fa
        ld hl,ln_m
        call ld_fa
        ld hl,sc_one
        call ld_fb
        call s_sub
        ld hl,ln_d
        call div_c
        ld hl,ln_z
        call st_fa
        ld hl,ln_z
        call ld_fb
        call s_mul
        ld hl,poly_t
        call st_fa
        ld hl,ln_poly
        ld b,4
        call horner
        ld hl,ln_z
        call mul_c
        ld a,(fa+FA_E)      ; * 2
        inc a
        ld (fa+FA_E),a
        ld hl,ln_t
        call st_fa
        ld a,(ln_e)         ; + e ln 2
        ld l,a
        add a,a
        sbc a,a
        ld h,a
        call s_flts
        ld hl,sc_ln2
        call mul_c
        ld hl,ln_t
        jp add_c

; ---- EXP ---------------------------------------------------------------------------------------------
; y = x / ln 2 = n + f (0 <= f < 1); e^x = 2^n e^(f ln 2), e^t by its series.
s_exp:
        ld hl,sc_log2e
        call mul_c
        ld hl,ex_y
        call st_fa
        call s_fixs         ; n = trunc(y), then floor
        ld a,(fa+FA_S)
        or a
        jr z,.fl
        ld de,-1
        add hl,de
.fl:    ld (ex_n),hl
        call s_flts         ; f = y - n
        ld hl,ex_t
        call st_fa
        ld hl,ex_y
        call ld_fa
        ld hl,ex_t
        call ld_fb
        call s_sub
        ld hl,sc_ln2        ; t = f ln 2
        call mul_c
        ld hl,poly_t
        call st_fa
        ld hl,exp_poly
        ld b,8
        call horner
        ld a,(ex_n)
        ld b,a
        ld a,(fa+FA_E)
        add a,b
        ld (fa+FA_E),a
        ret

; ---- variables -----------------------------------------------------------------------------------------
s_err:      db 0
sw_x:       ds 4
sw_r:       ds 4
sw_t:       ds 4
sw_n:       dw 0
sw_a:       ds 4
sw_c:       ds 4
sq_m:       ds 4
sq_y:       ds 4
sq_e:       db 0
ln_e:       db 0
ln_m:       ds 4
ln_d:       ds 4
ln_z:       ds 4
ln_t:       ds 4
ex_y:       ds 4
ex_t:       ds 4
ex_n:       dw 0

; =============================================================================================
; The two back ends for a program: the chip, or the Z80 with the routines above working on a
; stack of floats in memory. g_soft picks one. Errors from either go into g_err.
; =============================================================================================
SSTK_N  equ 8

be_reset:                   ; empty the Z80's stack
        ld hl,sstk
        ld (s_sp),hl
        ret

be_pushf:                   ; push the float at HL (HL moves past it)
        ld a,(g_soft)
        or a
        jp z,apu_pushf
        ld de,(s_sp)
        ldi
        ldi
        ldi
        ldi
        ld (s_sp),de
        ret

be_push16:                  ; push the 16-bit integer at HL
        ld a,(g_soft)
        or a
        jr nz,.s
        ld b,2
        jp apu_push
.s:     ld de,(s_sp)
        ldi
        ldi
        inc de
        inc de
        ld (s_sp),de
        ret

be_popf:                    ; pop a float into HL
        ld a,(g_soft)
        or a
        jp z,apu_popf
        push hl             ; (s_top uses HL and DE)
        call s_top
        pop de
        ldi
        ldi
        ldi
        ldi
        ret

be_pop16:                   ; pop a 16-bit integer into HL
        ld a,(g_soft)
        or a
        jr nz,.s
        ld b,2
        jp apu_pop
.s:     push hl
        call s_top
        pop de
        ldi
        ldi
        ret

s_top:                      ; HL -> the top entry, now popped
        ld hl,(s_sp)
        ld de,-4
        add hl,de
        ld (s_sp),hl
        ret

be_cmd:                     ; run command A
        ld c,a
        ld a,(g_soft)
        or a
        ld a,c
        jp z,g_cmd
        xor a
        ld (s_err),a
        ld a,c
        cp C_FLTS
        jr z,.flts
        cp C_FIXS
        jr z,.fixs
        cp C_PTOF
        jr z,.ptof
        cp C_FADD
        jr c,.unary         ; 01h..0Bh: the functions
        cp C_FDIV+1
        jr c,.binary        ; 10h..13h
        ret
.flts:  call s_top
        ld e,(hl)
        inc hl
        ld d,(hl)
        ex de,hl
        call s_flts
        jr .push
.fixs:  call s_pop_fa
        call s_fixs
        ld (s_tmp),hl
        ld hl,s_tmp
        call be_push16
        jr .err
.ptof:  ld hl,(s_sp)
        ld de,-4
        add hl,de
        call be_pushf
        ret
.unary: push af
        call s_pop_fa
        pop af
        ld hl,.utab-2
        add a,a
        ld e,a
        ld d,0
        add hl,de
        ld a,(hl)
        inc hl
        ld h,(hl)
        ld l,a
        call .jp
        jr .push
.binary:
        push af
        call s_top          ; FB = TOS, FA = the one under it
        ld de,fb
        call unpack
        call s_pop_fa
        pop af
        ld hl,.push         ; the operation returns to .push
        push hl
        cp C_FADD
        jp z,s_add
        cp C_FSUB
        jp z,s_sub
        cp C_FMUL
        jp z,s_mul
        jp s_div
.push:  ld hl,s_tmp
        call st_fa
        ld hl,s_tmp
        call be_pushf
.err:   ld a,(s_err)
        ld hl,g_err
        or (hl)
        ld (hl),a
        ret
.jp:    jp (hl)
.utab:  dw s_sqrt, s_sin, s_cos, s_tan, s_none, s_none, s_none, s_none, s_ln, s_exp

s_none: ret

s_pop_fa:                   ; FA = the top entry, popped
        call s_top
        ld de,fa
        jp unpack

g_soft:     db 0
s_sp:       dw sstk
s_tmp:      ds 4
sstk:       ds SSTK_N*4
