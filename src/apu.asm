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

; =============================================================================================
;  APU.COM - what the AM9511 arithmetic unit on the LINK 480Z's option board can do.
;  A CP/M program: SPACE (or RETURN) for the next page, ESC to go back to CP/M.
;  Assemble with sjasmplus (see Makefile).
; =============================================================================================

        org 100h
STACK_TOP equ 0C300h        ; under the CCP, so a plain RET would also do

start:
        ld (cpm_sp),sp
        ld sp,STACK_TOP
        ld a,8Fh            ; 80 columns
        out (CTL2),a
        ld a,MODE_OFF
        call hrg_mode_set
        call cls
        call apu_detect
        jr c,found
        ld bc,256*2+2
        call at
        ld hl,msg_none
        call puts
        ld bc,256*2+4
        call at
        ld hl,msg_anykey
        call puts
        call waitkey
        jp quit
found:
        ld bc,256*2+2
        call at
        ld hl,msg_cal
        call puts
        call calibrate
        call timer_init
        call apu_clock

pages:
        call page_title
        call page_arith
        call page_func
        call page_err
        call page_speed
        call page_graph_trig
        call page_graph_exp
        call page_graph_rose
        call page_mandel
        jr pages

; After a page: SPACE/RETURN for the next, ESC to quit.
next_page:
        ld bc,256*0+23
        call at
        ld hl,msg_next
        call puts
.k:     call waitkey
        cp 1Bh
        jp z,quit
        cp ' '
        ret z
        cp 0Dh
        ret z
        jr .k

quit:
        call timer_stop
        ld a,MODE_OFF
        call hrg_mode_set
        ld a,0Fh            ; 40 columns, as CP/M had it
        out (CTL2),a
        call cls
        ld e,0Ch
        ld c,2
        call 5
        jp 0

msg_cal:    db "Timing the status port...",0
msg_none:   db "No AM9511 found at ports 28h/29h (option board, chip select by A2).",0
msg_anykey: db "Press any key to return to CP/M.",0
msg_next:   db " SPACE: next page    ESC: back to CP/M ",0

; ---- page header ------------------------------------------------------------------------------
header:                     ; HL -> page title. Clears the screen, title on row 0, ruler on row 1
        push hl
        ld a,MODE_OFF
        call hrg_mode_set
        call cls
        ld bc,256*0+0
        call at
        ld hl,msg_head
        call puts
        pop hl
        call puts
        ld bc,256*0+1
        call at
        ld b,80
.r:     ld a,0CCh           ; a thin bar
        call putc
        djnz .r
        ret
msg_head:   db "AM9511 ARITHMETIC PROCESSOR  -  ",0

; =============================================================================================
page_title:
        ld hl,t_title
        call header
        ld hl,title_text
.l:     ld a,(hl)
        cp 0FFh
        jr z,.clk
        ld c,a
        inc hl
        ld b,(hl)
        inc hl
        call at
        call puts
        jr .l
.clk:   ld bc,256*2+15
        call at
        ld hl,msg_clock
        call puts
        ld hl,us_sqrt
        call print_float
        ld hl,msg_us
        call puts
        ld bc,256*2+16
        call at
        ld hl,msg_clock2
        call puts
        ld hl,clock_mhz
        call print_float
        ld hl,msg_mhz
        call puts
        ld bc,256*2+17
        call at
        ld hl,msg_poll
        call puts
        ld hl,poll_t
        call print_float
        ld hl,msg_poll2
        call puts
        jp next_page

t_title:    db "WHAT IT IS",0
msg_clock:  db "Here one square root (782 to 814 of the chip's clocks) takes ",0
msg_us:     db " us,",0
msg_clock2: db "so the chip's clock is about ",0
msg_mhz:    db " MHz.",0
msg_poll:   db "(A status poll takes ",0
msg_poll2:  db " T-states on this 480Z: 33 on paper.)",0
title_text:
        db 3,2,"The AM9511 is AMD's 1977 arithmetic processing unit: a calculator on a chip,",0
        db 4,2,"with a stack of eight 16-bit words. It does 16- and 32-bit integer arithmetic",0
        db 5,2,"and 32-bit floating point, with square root, trig, logs and powers built in.",0
        db 7,2,"On the LINK 480Z it is on the option board, at ports 28h (data) and 29h",0
        db 8,2,"(command and status). Its PAUSE line holds the Z80 in WAIT if it is touched",0
        db 9,2,"while busy, so this program reads the status register first, every time.",0
        db 11,2,"Operands are pushed onto its stack a byte at a time, a command byte starts",0
        db 12,2,"the work, and results are read back off the stack. Floats have a 24-bit",0
        db 13,2,"mantissa (about 7 digits) and a range of about 1E-19 to 1E+18.",0
        db 19,2,"Pages: arithmetic, functions, the status register, speed, graphs, Mandelbrot.",0
        db 0FFh

; =============================================================================================
; Test pages: each line runs a little program on the chip and shows what came back.
; Columns: what, the chip's answer, the exact answer, the time, the status.
COL_RES equ 30
COL_EX  equ 47
COL_T   equ 63
COL_ST  equ 71              ; 7 characters of status, then S at 78, Z at 79

page_arith:
        ld hl,t_arith
        call header
        ld hl,page_arith_t
        call run_page
        jp next_page
t_arith:    db "BASIC ARITHMETIC",0

page_func:
        ld hl,t_func
        call header
        ld hl,page_func_t
        call run_page
        ld bc,256*2+20
        call at
        ld hl,msg_func1
        call puts
        ld bc,256*2+21
        call at
        ld hl,msg_func2
        call puts
        jp next_page
t_func:     db "BUILT-IN FUNCTIONS",0
msg_func1:  db "The functions use the stack below their argument as working space: whatever",0
msg_func2:  db "is there is lost, so values to keep go back to the Z80's memory first.",0

page_err:
        ld hl,t_err
        call header
        ld hl,page_err_t
        call run_page
        ld bc,256*2+18
        call at
        ld hl,msg_err1
        call puts
        ld bc,256*2+19
        call at
        ld hl,msg_err2
        call puts
        ld bc,256*2+20
        call at
        ld hl,msg_err3
        call puts
        jp next_page
t_err:      db "THE STATUS REGISTER",0
msg_err1:   db "Status: bit 7 busy, 6 sign (S), 5 zero (Z), 4-1 error code, 0 carry.",0
msg_err2:   db "Errors: 1000 divide by zero, 0100 negative argument (sqrt, log), 1100",0
msg_err3:   db "argument too large (asin, acos, exp), xx10 underflow, xx01 overflow.",0

; HL -> a page of tests (from tools/gen.py): count, then per test: dw label, exact; db n operands,
; (kind, bytes)...; db n commands, commands...; db result kind (1 float, 2 16-bit, 3 32-bit).
run_page:
        ld bc,256*0+2
        call at
        ld de,hdr_cols
        ex de,hl
        call puts
        ex de,hl
        ld b,(hl)
        inc hl
        ld c,4              ; first row
.t:     push bc
        ld a,c
        ld (row),a
        ld e,(hl)           ; label
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ld b,0
        ld c,a
        call at
        ex de,hl
        call puts
        pop hl
        ld e,(hl)           ; exact
        inc hl
        ld d,(hl)
        inc hl
        ld (exact),de
        ld b,(hl)           ; operands
        inc hl
        ld a,b
        or a
        jr z,.cmds
.op:    push bc
        ld a,(hl)
        inc hl
        ld b,4
        cp 2
        jr nz,.o4
        ld b,2
.o4:    call apu_push
        pop bc
        djnz .op
.cmds:  ld de,0
        ld (polls),de
        ld b,(hl)
        inc hl
.cm:    push bc
        ld a,(hl)
        inc hl
        cp 0FFh             ; a float to push here
        jr nz,.cc
        call apu_pushf
        jr .cn
.cc:    push hl
        call apu_cmd_timed
        pop hl
.cn:    pop bc
        djnz .cm
        ld a,(hl)           ; result kind
        inc hl
        push hl
        call show_result
        pop hl
        pop bc
        inc c
        djnz .t
        ret

hdr_cols:   db "OPERATION                     THE AM9511 SAYS  EXACT           TIME    STATUS",0

; Pop and print the result of kind A, then the exact answer, the time and the status.
show_result:
        push af
        ld a,(row)
        ld c,a
        ld b,COL_RES
        call at
        pop af
        cp 2
        jr z,.s16
        cp 3
        jr z,.s32
        ld hl,res
        call apu_popf
        ld hl,res
        call print_float
        jr .ex
.s16:   ld hl,res
        ld b,2
        call apu_pop
        ld hl,(res)
        call print_s16
        jr .ex
.s32:   ld hl,res
        ld b,4
        call apu_pop
        ld hl,res
        call print_s32
.ex:    ld a,COL_EX
        call tab
        ld hl,(exact)
        call puts
        ld a,COL_T          ; time in microseconds, from the measured poll time
        call tab
        ld hl,(polls)
        call polls_to_us
        call print_u16
        ld a,'u'
        call putc
        ld a,'s'
        call putc
        ld a,COL_ST
        call tab
        jp print_status

; The last command's status: error decoded, or "ok", then S/Z flags.
print_status:
        ld a,(last_status)
        rrca
        and 0Fh             ; error code
        ld hl,st_ok
        jr z,.p
        ld c,a
        and 0Ch
        ld hl,st_big
        cp 0Ch
        jr z,.p
        ld hl,st_div
        cp 08h
        jr z,.p
        ld hl,st_neg
        cp 04h
        jr z,.p
        ld a,c
        ld hl,st_under
        and 2
        jr nz,.p
        ld hl,st_over
.p:     call puts
        ld a,(last_status)
        bit 6,a
        ld a,' '
        jr z,.s
        ld a,'S'
.s:     call putc
        ld a,(last_status)
        bit 5,a
        ld a,' '
        jr z,.z
        ld a,'Z'
.z:     jp putc
st_ok:      db "ok     ",0       ; 7 wide: with the S and Z flags the line ends at column 79
st_div:     db "DIV/0  ",0
st_neg:     db "NEG ARG",0
st_big:     db "TOO BIG",0
st_under:   db "UNDERFL",0
st_over:    db "OVERFL ",0

; =============================================================================================
; Speed: each command 16 times; then a 16 x 16 multiply race, the chip against the Z80.
page_speed:
        ld hl,t_speed
        call header
        ld bc,256*0+2
        call at
        ld hl,msg_speed
        call puts
        ld hl,page_speed_t
        ld b,(hl)
        inc hl
        ld c,0              ; entry number
.e:     push bc
        ld a,c              ; two columns of 11
        ld b,0
        cp 11
        jr c,.c1
        sub 11
        ld b,40
.c1:    add a,4
        ld c,a
        call at
        ld b,4              ; the name
.nm:    ld a,(hl)
        inc hl
        call putc
        djnz .nm
        ld (sp_entry),hl
        ld de,0
        ld (polls),de
        ld b,16
.rep:   push bc
        ld hl,(sp_entry)
        ld b,(hl)           ; operands
        inc hl
.op:    push bc
        ld a,(hl)
        inc hl
        ld b,4
        cp 2
        jr nz,.o4
        ld b,2
.o4:    call apu_push
        pop bc
        djnz .op
        ld a,(hl)           ; command
        inc hl
        ld c,(hl)           ; result kind
        push bc
        call apu_cmd_timed
        pop bc
        ld b,4
        ld a,c
        cp 2
        jr nz,.r4
        ld b,2
.r4:    ld hl,res
        call apu_pop
        pop bc
        djnz .rep
        ld hl,(sp_entry)    ; step past this entry
        ld b,(hl)
        inc hl
.sk:    ld a,(hl)
        inc hl
        ld de,4
        cp 2
        jr nz,.s4
        ld de,2
.s4:    add hl,de
        djnz .sk
        inc hl
        inc hl
        ld (sp_entry),hl
        ; microseconds = polls * 33 / 4 / 16 runs, and operations a second = 1E6 / that: on the chip
        ld a,3
        call spc
        ld hl,polls
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,us_poll       ; * microseconds a poll / 16
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,f_16
        call apu_pushf
        ld a,C_FDIV
        call apu_cmd        ; [us]
        ld a,C_PTOF
        call apu_cmd
        ld hl,f_half        ; rounded to a whole number
        call apu_pushf
        ld a,C_FADD
        call apu_cmd
        ld a,C_FIXS
        call apu_cmd
        ld hl,sp_us
        ld b,2
        call apu_pop
        ld hl,(sp_us)
        call print_u16
        ld hl,msg_us2
        call puts
        ld hl,f_million     ; [us 1E6]
        call apu_pushf
        ld a,C_XCHF
        call apu_cmd
        ld a,C_FDIV
        call apu_cmd
        ld a,1Eh            ; FIXD
        call apu_cmd
        ld hl,res
        ld b,4
        call apu_pop
        ld hl,res
        call print_s32
        ld hl,msg_pers
        call puts
.nx:    ld hl,(sp_entry)
        pop bc
        inc c
        dec b
        jp nz,.e
        call race
        jp next_page

spc:    ld b,a
        jp spaces

t_speed:    db "SPEED OF EACH COMMAND",0
msg_speed:  db "Command      time      per second         Command      time      per second",0
msg_us2:    db " us  ",0
msg_pers:   db "/s",0
f_million:  db 0,24h,0F4h,14h   ; 1,000,000 = 0.953674 * 2^20
f_half:     db 0,0,80h,00h      ; 0.5

; 16 x 16 multiply, a second of each: the chip (push, push, SMUL, pop) against the Z80 alone.
race:
        ld bc,256*2+17
        call at
        ld hl,msg_race1
        call puts
        ld hl,0
        ld (count),hl
        call tick
        ld hl,(frames)
        ld de,50
        add hl,de
        ld (deadline),hl
.c:     ld hl,race_a
        ld b,2
        call apu_push
        ld hl,race_b
        ld b,2
        call apu_push
        ld a,6Eh            ; SMUL
        call apu_cmd
        ld hl,res
        ld b,2
        call apu_pop
        ld hl,(count)
        inc hl
        ld (count),hl
        call tick
        ld hl,(frames)
        ld de,(deadline)
        or a
        sbc hl,de
        jr c,.c
        ld hl,(count)
        call print_u16
        ld hl,msg_race2
        call puts
        ld bc,256*2+18
        call at
        ld hl,msg_race3
        call puts
        ld hl,0
        ld (count),hl
        call tick
        ld hl,(frames)
        ld de,50
        add hl,de
        ld (deadline),hl
.z:     ld de,(race_a)
        ld bc,(race_b)
        call mul16          ; DEHL = DE * BC
        ld hl,(count)
        inc hl
        ld (count),hl
        call tick
        ld hl,(frames)
        ld de,(deadline)
        or a
        sbc hl,de
        jr c,.z
        ld hl,(count)
        call print_u16
        ld hl,msg_race2
        call puts
        ld bc,256*2+20
        call at
        ld hl,msg_race4
        jp puts

msg_race1:  db "A second of 16 x 16 multiplies:  AM9511, with the transfers ",0
msg_race2:  db " done",0
msg_race3:  db "                                  Z80, shift and add      ",0
msg_race4:  db "The times above are the chip's alone; the Z80 also has to move the bytes.",0
race_a:     dw 12345
race_b:     dw 2345

; Unsigned 16 x 16 -> 32: DEHL = DE * BC (shift and add).
mul16:
        ld hl,0
        ld a,16
.l:     add hl,hl
        rl e
        rl d
        jr nc,.n
        add hl,bc
        jr nc,.n
        inc de
.n:     dec a
        jr nz,.l
        ret

        include "io.asm"
        include "fp.asm"
        include "graph.asm"
        include "softfp.asm"
        include "mandel.asm"

; ---- variables ------------------------------------------------------------------------------------
cpm_sp:     dw 0
row:        db 0
exact:      dw 0
res:        ds 4
sp_entry:   dw 0
sp_us:      dw 0
count:      dw 0
deadline:   dw 0

        include "../build/gen.inc"

end_of_file:
BSS         equ (end_of_file + 255) & 0FF00h
queue       equ BSS                 ; QMAX entries of 3 bytes
shadow      equ BSS + 1024          ; the high-resolution screen (80 x 192), for read-modify-write
        assert shadow + 80*192 <= STACK_TOP - 256
