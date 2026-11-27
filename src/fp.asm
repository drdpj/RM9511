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
; The AM9511 arithmetic processing unit on the 480Z option board.
;
; Service manual, option board sheet 5: the 9511 shares a port group with the option CTC, split by
; A2, so it is at 28h-2Bh; A0 is its C/D line: 28h data, 29h command (write) / status (read).
; Link L1 clocks it at 2 or 4 MHz. Its PAUSE output drives the Z80's WAIT, so a data access or a
; command while it is busy would hold the CPU until it finishes: everything here polls the busy bit
; first (reading the status is always allowed).
;
; Status: bit 7 busy, 6 sign, 5 zero, 4-1 error, 0 carry.
; Floats: 24-bit normalised mantissa, then a byte of sign (bit 7) and 7-bit two's complement
; exponent. Operands go onto the chip's stack least significant byte first, and come off most
; significant first.
; ---------------------------------------------------------------------------------------------

APU_D   equ 28h
APU_C   equ 29h
C_FADD  equ 10h
C_FSUB  equ 11h
C_FMUL  equ 12h
C_FDIV  equ 13h
C_SQRT  equ 01h
C_SIN   equ 02h
C_COS   equ 03h
C_EXP   equ 0Ah
C_FIXS  equ 1Fh
C_FLTS  equ 1Dh
C_CHSF  equ 15h
C_PTOF  equ 17h
C_POPF  equ 18h
C_XCHF  equ 19h
C_PUPI  equ 1Ah
C_SADD  equ 6Ch
C_SSUB  equ 6Dh
C_SMUU  equ 76h
C_PTOS  equ 77h

apu_wait:                   ; wait while busy; A = status
        in a,(APU_C)
        rla
        jr c,apu_wait
        rra
        ret

apu_cmd:                    ; A = command
        push af
        call apu_wait
        pop af
        out (APU_C),a
        ret

apu_push:                   ; push B bytes from HL (low first); HL moves past them, BC kept
        push bc
        push bc
        call apu_wait
        pop bc
        ld c,APU_D
        otir
        pop bc
        ret

apu_pushf:                  ; push the float at HL
        ld b,4
        jr apu_push

apu_pop:                    ; pop B bytes into HL.. (the chip gives the high byte first); BC, DE kept
        push bc
        push de
        push bc
        call apu_wait
        pop bc
        ld e,b
        ld d,0
        add hl,de
        dec hl
        ld c,APU_D
        indr
        pop de
        pop bc
        ret

apu_popf:
        ld b,4
        jr apu_pop

; Run command A and count the status polls until it is done: polls += count. A poll is 33 T-states,
; so time = polls * 33 / 4 microseconds at the Z80's 4 MHz.
apu_cmd_timed:
        push af
        call apu_wait
        pop af
        ld hl,(polls)
        out (APU_C),a
.w:     inc hl              ; 6
        in a,(APU_C)        ; 11
        rla                 ; 4
        jr c,.w             ; 12
        dec hl              ; the last poll found it idle
        ld (polls),hl
        rra
        ld (last_status),a
        ret

; Is the 9511 there? Carry set if 1.5 + 1.5 comes back as 3.0. Every wait has a timeout, so an empty
; socket (status reads FFh: busy for ever) or a different chip is just "no".
apu_detect:
        call .wait
        ret nc
        ld hl,f_one5
        ld c,APU_D
        ld b,4
        otir
        ld hl,f_one5
        ld b,4
        otir
        ld a,C_FADD
        out (APU_C),a
        call .wait
        ret nc
        ld hl,det_buf+3
        ld c,APU_D
        ld b,4
        indr
        ld hl,det_buf
        ld de,f_three
        ld b,4
.cmp:   ld a,(de)
        cp (hl)
        jr nz,.no
        inc hl
        inc de
        djnz .cmp
        scf
        ret
.no:    or a
        ret
.wait:                      ; carry set when idle; clear on a timeout
        ld de,8000
.w:     in a,(APU_C)
        rla
        ccf
        ret c
        dec de
        ld a,d
        or e
        jr nz,.w
        ret

; ---- how long a status poll takes on this machine -------------------------------------------------
; The 480Z may add wait states to I/O on the option board, so the poll loop (INC HL, IN, RLA, JR C:
; 33 T-states on paper) is timed for real. CTC channel 3 counts frame blanks (50 Hz, 79872 T-states
; each) while two loops of 3 x 65536 passes run:
;   A: DEC BC / LD A,B / OR C / JR NZ            26 T-states on paper
;   B: the same with IN A,(29h) added
; The IN really costs tB - tA, and the poll's other instructions 22/26 of tA, so a poll takes
; tB - tA + tA * 22/26 (worked out on the chip).
calibrate:
        ld a,57h            ; channel 3: counter, no interrupt, rising edge, constant follows, reset
        out (CTC3),a
        xor a               ; 256
        out (CTC3),a
        call .start
        ld d,3
.oa:    ld bc,0
.la:    dec bc
        ld a,b
        or c
        jr nz,.la
        dec d
        jr nz,.oa
        call .stop
        ld (cal_a),hl
        call .start
        ld d,3
.ob:    ld bc,0
.lb:    dec bc
        in a,(APU_C)
        ld a,b
        or c
        jr nz,.lb
        dec d
        jr nz,.ob
        call .stop
        ld (cal_b),hl
        ld a,03h            ; channel 3 back to reset, as CP/M left it
        out (CTC3),a
        ; tA, tB = frames * 79872 / 196608 T-states a pass; poll = tB - tA + tA * 22/26
        ld hl,cal_b
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,cal_a
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld a,C_FSUB         ; fb - fa
        call apu_cmd
        ld hl,cal_a
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,f_22_26
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld a,C_FADD         ; fb - fa + fa * 22/26 (frames)
        call apu_cmd
        ld hl,f_cal_k       ; -> T-states a poll
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld a,C_PTOF
        call apu_cmd
        ld hl,poll_t
        call apu_popf
        ld hl,f_quarter     ; -> microseconds a poll
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,us_poll
        jp apu_popf
.start:                     ; wait for the frame count to move, then note it
        in a,(CTC3)
        ld e,a
.s:     in a,(CTC3)
        cp e
        jr z,.s
        ld (cal_c0),a
        ret
.stop:                      ; HL = frames since .start
        in a,(CTC3)
        ld e,a
        ld a,(cal_c0)
        sub e
        ld l,a
        ld h,0
        ret

; Measure the chip's clock: 64 square roots of 2 (782-814 clocks each), timed in polls; the
; arithmetic is done on the chip. Leaves microseconds a root at us_sqrt, the clock in MHz at clock_mhz.
apu_clock:
        ld hl,0
        ld (polls),hl
        ld b,64
.l:     push bc
        ld hl,f_two
        call apu_pushf
        ld a,C_SQRT
        call apu_cmd_timed
        ld hl,scratch
        call apu_popf
        pop bc
        djnz .l
        ld hl,polls         ; us a root = polls * us_poll / 64
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,us_poll
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,f_64
        call apu_pushf
        ld a,C_FDIV
        call apu_cmd
        ld hl,us_sqrt
        call apu_popf
        ld hl,n798          ; MHz = clocks / microseconds
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,us_sqrt
        call apu_pushf
        ld a,C_FDIV
        call apu_cmd
        ld hl,clock_mhz
        jp apu_popf

n798:   dw SQRT_CYCLES

; Microseconds for HL polls, rounded, in HL (worked out on the chip).
polls_to_us:
        ld (pt_n),hl
        ld hl,pt_n
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,us_poll
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,f_half_c
        call apu_pushf
        ld a,C_FADD
        call apu_cmd
        ld a,C_FIXS
        call apu_cmd
        ld hl,pt_n
        ld b,2
        call apu_pop
        ld hl,(pt_n)
        ret
f_half_c:   db 0,0,80h,00h  ; 0.5

; ---- printing a float, worked out on the chip ------------------------------------------------------
; 7 significant digits: fixed point for 1E-3 .. 1E+7, otherwise d.ddddddE+nn. Each digit is found by
; subtracting 1.0 until the chip's sign flag says the result went negative.
print_float:                ; HL -> float
        ld de,pf_v
        ld bc,4
        ldir
        ld a,(pf_v+2)
        bit 7,a
        jr nz,.nz
        ld a,'0'
        jp putc
.nz:    ld a,(pf_v+3)
        bit 7,a
        jr z,.pos
        res 7,a
        ld (pf_v+3),a
        ld a,'-'
        call putc
.pos:   xor a
        ld (pf_e),a
        ld hl,pf_v
        call apu_pushf      ; [m]
.up:    ld hl,f_ten         ; while m >= 10: m /= 10
        call cmp_tos
        jr c,.dn
        ld hl,f_ten
        call apu_pushf
        ld a,C_FDIV
        call apu_cmd
        ld hl,pf_e
        inc (hl)
        jr .up
.dn:    ld hl,f_one         ; while m < 1: m *= 10
        call cmp_tos
        jr nc,.rnd
        ld hl,f_ten
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,pf_e
        dec (hl)
        jr .dn
.rnd:   ld hl,f_round       ; round to 7 digits
        call apu_pushf
        ld a,C_FADD
        call apu_cmd
        ld hl,f_ten
        call cmp_tos
        jr c,.lay
        ld hl,f_ten
        call apu_pushf
        ld a,C_FDIV
        call apu_cmd
        ld hl,pf_e
        inc (hl)
.lay:   ld a,(pf_e)         ; layout
        ld e,a
        bit 7,a
        jr z,.epos
        cp -3
        jr c,.sci
        ld a,'0'            ; 0.000ddddddd
        call putc
        ld a,'.'
        call putc
        ld a,(pf_e)
        neg
        dec a
        jr z,.d7
        ld b,a
.z:     ld a,'0'
        call putc
        djnz .z
.d7:    ld b,7
        ld c,0FFh           ; no point among the digits
        call digits
        jp .pop
.epos:  cp 7
        jr nc,.sci
        inc a               ; point after e+1 digits
        ld c,a
        ld b,7
        call digits
        jp .pop
.sci:   ld b,7
        ld c,1
        call digits
        ld a,'E'
        call putc
        ld a,(pf_e)
        ld c,'+'
        bit 7,a
        jr z,.ep
        neg
        ld c,'-'
.ep:    ld e,a
        ld a,c
        call putc
        ld a,e
        ld c,'0'-1
.t:     inc c
        sub 10
        jr nc,.t
        add a,10+'0'
        ld e,a
        ld a,c
        call putc
        ld a,e
        call putc
.pop:   ld a,C_POPF         ; drop m
        jp apu_cmd

; B digits of the m on the chip's stack (0 <= m < 10), a point after C of them (C = 7 or more: none,
; and no trailing point).
digits:
.d:     push bc
        ld c,'0'
.s:     ld hl,f_one         ; m >= 1 ? m -= 1, digit++
        call cmp_tos
        jr c,.dig
        ld hl,f_one
        call apu_pushf
        ld a,C_FSUB
        call apu_cmd
        inc c
        jr .s
.dig:   ld a,c
        call putc
        ld hl,f_ten         ; m *= 10
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        pop bc
        dec c
        jr nz,.np
        ld a,b
        cp 1
        jr z,.np
        ld a,'.'
        call putc
.np:    djnz .d
        ret

; Compare TOS with the float at HL, leaving TOS alone: carry set if TOS < (HL).
; (Copy TOS, push the other, subtract, read the sign from the status register, drop the difference.)
cmp_tos:
        push bc
        push hl
        ld a,C_PTOF
        call apu_cmd
        pop hl
        call apu_pushf
        ld a,C_FSUB
        call apu_cmd
        call apu_wait       ; A = status
        and 40h             ; sign
        push af
        ld a,C_POPF
        call apu_cmd
        pop af
        pop bc
        add a,0C0h          ; carry set if the sign bit was set
        ret

; ---- variables ---------------------------------------------------------------------------------------
polls:      dw 0
last_status: db 0
det_buf:    ds 4
scratch:    ds 4
pf_v:       ds 4
pf_e:       db 0
us_sqrt:    ds 4
clock_mhz:  ds 4
us_poll:    ds 4
poll_t:     ds 4
cal_a:      dw 0
cal_b:      dw 0
cal_c0:     db 0
pt_n:       dw 0
