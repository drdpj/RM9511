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
; Graphs in HRG high resolution: 320 x 192, 4 colours, 4 pixels a byte (the leftmost in bits 1-0).
; Every point is worked out by the AM9511. Pixels are set in a shadow copy of the screen in RAM
; (the CPU can't read HRG memory while it is showing) and the changed bytes go through the queue.
; ---------------------------------------------------------------------------------------------

G_PUSH  equ 0FFh            ; in a graph program: push the next 4 bytes (a float)
G_END   equ 0FEh

pal_graph:  db 0,7,6,5, 0,7,6,5, 0,7,6,5, 0,7,6,5    ; black, white, yellow, cyan

; Start a graph page: text rows 20-22 from HL (a list of row,col,text,0 ... 0FFh), screen cleared.
graph_begin:
        push hl
        call cls
        ld hl,pal_black
        call set_palette
        ld a,MODE_HIGH
        call hrg_mode_set
        call hrg_clear
        ld hl,shadow
        ld de,shadow+1
        ld bc,80*192-1
        ld (hl),0
        ldir
        ld hl,pal_graph
        call set_palette
        pop hl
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
.t:     ld hl,0
        ld (g_points),hl
        jp zero_frames

; Plot: HL = x (0..319), E = y (0..191), A = colour (0..3). Off-screen points are ignored.
plot:
        ld (pl_col),a
        ld a,e
        cp 192
        ret nc
        ld a,h
        or a
        jr z,.x
        dec a
        ret nz
        ld a,l
        cp 64
        ret nc
.x:     ld a,l
        and 3
        ld (pl_pix),a
        srl h
        rr l
        srl h
        rr l
        ld a,l
        ld (pl_byte),a      ; column
        ld d,e              ; HRG row
        ld l,e              ; shadow + y * 80 + column
        ld h,0
        add hl,hl
        add hl,hl
        add hl,hl
        add hl,hl
        push hl
        add hl,hl
        add hl,hl
        pop bc
        add hl,bc
        ld bc,shadow
        add hl,bc
        ld a,(pl_byte)
        ld c,a
        ld b,0
        add hl,bc
        ld a,(pl_pix)       ; mask and colour for the pixel
        ld b,a
        ld a,(pl_col)
        ld c,0FCh
        inc b
        jr .s
.sh:    add a,a
        add a,a
        rlc c
        rlc c
.s:     djnz .sh
        ld b,a
        ld a,(hl)
        and c
        or b
        ld (hl),a
        ld e,c              ; (keep the column for qput)
        ld a,(pl_byte)
        ld e,a
        ld a,(hl)
        jp qput             ; D = row, E = column, A = byte

; A vertical run at x = HL from y = C to y = E (inclusive), colour A.
vline:
        ld (vl_col),a
        ld a,c
        cp e
        jr c,.o
        ld d,c              ; make C the smaller
        ld c,e
        ld e,d
.o:     ld b,e
.l:     push bc
        push hl
        ld e,c
        ld a,(vl_col)
        call plot
        pop hl
        pop bc
        ld a,c
        cp b
        ret z
        inc c
        jr .l

; A horizontal line at y = E from x = 0 to 319, colour A.
hline:
        ld hl,0
.l:     push hl
        push de
        push af
        call plot
        pop af
        pop de
        pop hl
        inc hl
        ld b,a
        ld a,h
        cp 1
        ld a,b
        jr nz,.l
        ld b,a
        ld a,l
        cp 64
        ld a,b
        jr nz,.l
        ret

; ---- a function graph ----------------------------------------------------------------------------
; IX -> dw x origin; db y origin, colour; x scale, y scale (floats); then a program run on x: command
; bytes, G_PUSH + 4 bytes, FDh/FBh (pop to T1/T2 in the Z80's memory), FCh/FAh (push them back),
; ending G_END. For x = 0..319: v = (x - x0) * xs, the program, y = y0 - FIXS(result * ys).
; It runs on the chip or on the Z80 (g_soft: see softfp.asm). A point the maths flags as an error
; (log of a negative number, FIXS overflow...) is skipped.
graph_fn:
        call be_reset
        ld a,0FFh
        ld (g_prev),a
        ld hl,0
        ld (g_x),hl
.pt:    ld hl,(g_x)         ; v = (x - x0) as a 16-bit integer
        ld e,(ix+0)
        ld d,(ix+1)
        or a
        sbc hl,de
        ld (g_tmp),hl
        ld hl,g_tmp
        call be_push16
        xor a
        ld (g_err),a
        ld a,C_FLTS
        call be_cmd
        push ix
        pop hl
        ld de,4
        add hl,de           ; the x scale
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        push ix             ; the program
        pop hl
        ld de,12
        add hl,de
.pr:    ld a,(hl)
        inc hl
        cp G_END
        jr z,.done
        cp G_PUSH
        jr nz,.t
        call be_pushf       ; (moves HL past the float)
        jr .pr
.t:     cp 0FAh             ; FDh/FBh: pop to T1/T2; FCh/FAh: push T1/T2
        jr c,.c
        push hl
        ld hl,g_t1
        bit 1,a
        jr z,.t1
        ld hl,g_t2
.t1:    bit 0,a
        jr z,.push
        call be_popf
        pop hl
        jr .pr
.push:  call be_pushf
        pop hl
        jr .pr
.c:     push hl
        call be_cmd
        pop hl
        jr .pr
.done:  push ix
        pop hl
        ld de,8
        add hl,de           ; the y scale
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        ld a,C_FIXS
        call be_cmd
        ld hl,g_tmp
        call be_pop16
        ld hl,(g_points)
        inc hl
        ld (g_points),hl
        ld a,(g_err)
        or a
        jr nz,.skip
        ld a,(ix+2)         ; y = y0 - v, if it lands on the screen
        ld e,a
        ld d,0
        ld hl,(g_tmp)
        ex de,hl
        or a
        sbc hl,de
        bit 7,h
        jr nz,.skip
        ld a,h
        or a
        jr nz,.skip
        ld a,l
        cp 192
        jr nc,.skip
        ld e,a              ; join it to the last point if that was close
        ld a,(g_prev)
        cp 0FFh
        jr z,.dot
        ld c,a
        sub e
        jr nc,.ab
        neg
.ab:    cp 60
        jr nc,.dot
        ld a,e
        ld (g_prev),a
        ld hl,(g_x)
        ld a,(ix+3)
        call vline
        jr .nx
.dot:   ld a,e
        ld (g_prev),a
        ld hl,(g_x)
        ld a,(ix+3)
        call plot
        jr .nx
.skip:  ld a,0FFh
        ld (g_prev),a
.nx:    call tick
        call getkey         ; ESC goes back to CP/M
        cp 1Bh
        jp z,quit
        ld hl,(g_x)
        inc hl
        ld (g_x),hl
        ld de,320
        or a
        sbc hl,de
        jp c,.pt
        jp qflush

g_cmd:                      ; run command A on the chip, noting any error it reports
        call apu_cmd
        call apu_wait
        and 1Eh
        ld hl,g_err
        or (hl)
        ld (hl),a
        ret

; ---- a graph page: the program explained, then drawn by the chip, then by the Z80 alone ----------------
; HL -> page descriptor: dw explanation text, graph text, draw routine.
graph_page:
        ld e,(hl)
        inc hl
        ld d,(hl)
        inc hl
        push hl
        ex de,hl
        push hl
        ld hl,t_prog
        call header
        pop hl
        call put_texts
        call next_page
        pop hl
        ld e,(hl)           ; graph text
        inc hl
        ld d,(hl)
        inc hl
        ld (gp_text),de
        ld e,(hl)           ; draw routine
        inc hl
        ld d,(hl)
        ld (gp_draw),de
        xor a               ; the chip
        ld (g_soft),a
        call gp_run
        ld (gp_chip),hl
        ld bc,256*0+21
        call at
        ld hl,msg_gchip
        call puts
        call gp_time
        ld bc,256*0+23
        call at
        ld hl,msg_gnext
        call puts
.k:     call waitkey
        cp 1Bh
        jp z,quit
        cp ' '
        jr z,.z
        cp 0Dh
        jr nz,.k
.z:     ld a,1              ; the Z80 alone
        ld (g_soft),a
        call gp_run
        ld (gp_z80),hl
        ld bc,256*0+21
        call at
        ld hl,msg_gchip
        call puts
        ld hl,(gp_chip)
        call gp_secs
        ld bc,256*0+22
        call at
        ld hl,msg_gz80
        call puts
        call gp_time
        ld hl,msg_gratio    ; how many times as long: on the chip, of course
        call puts
        ld hl,gp_z80
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld hl,gp_chip
        ld b,2
        call apu_push
        ld a,C_FLTS
        call apu_cmd
        ld a,C_FDIV
        call apu_cmd
        ld hl,f_ten
        call apu_pushf
        ld a,C_FMUL
        call apu_cmd
        ld hl,f_half_c
        call apu_pushf
        ld a,C_FADD
        call apu_cmd
        ld a,C_FIXS
        call apu_cmd
        ld hl,gp_ratio
        ld b,2
        call apu_pop
        ld hl,(gp_ratio)
        call print_tenths
        ld hl,msg_gratio2
        call puts
        xor a
        ld (g_soft),a
        jp next_page

gp_run:                     ; draw it once; HL = frames taken
        ld hl,(gp_text)
        call graph_begin
        ld hl,(gp_draw)
        call .jp
        call qflush
        call tick
        ld hl,(frames)
        ret
.jp:    jp (hl)

gp_time:                    ; "N points in S.S seconds" from g_points and frames
        ld hl,(g_points)
        call print_u16
        ld hl,msg_pts
        call puts
        call tick
        ld hl,(frames)
gp_secs:
        ld c,5
        call div16_8
        call print_tenths
        ld hl,msg_secs
        jp puts

put_texts:                  ; HL -> row, col, text, 0 ... 0FFh
        ld a,(hl)
        cp 0FFh
        ret z
        ld c,a
        inc hl
        ld b,(hl)
        inc hl
        call at
        call puts
        jr put_texts

t_prog:     db "THE PROGRAM SENT TO THE CHIP FOR EACH POINT",0
msg_gchip:  db "AM9511:    ",0
msg_gz80:   db "Z80 alone: ",0
msg_gnext:  db " SPACE: draw it again with the Z80 alone    ESC: back to CP/M ",0
msg_gratio: db "  (",0
msg_gratio2: db " times as long)",0
msg_pts:    db " points in ",0
msg_secs:   db " seconds",0

page_graph_trig:
        ld hl,gp_trig
        jp graph_page
page_graph_exp:
        ld hl,gp_exp
        jp graph_page
page_graph_rose:
        ld hl,gp_rose
        jp graph_page

gp_trig:    dw expl_trig, txt_trig, draw_trig
gp_exp:     dw expl_exp, txt_exp, draw_exp
gp_rose:    dw expl_rose, txt_rose, draw_rose

draw_trig:
        ld e,96             ; axes, ticks every pi/2 (40 pixels)
        ld a,1
        call hline
        ld hl,160
        ld c,0
        ld e,191
        ld a,1
        call vline
        ld hl,0
.tk:    push hl
        ld c,93
        ld e,99
        ld a,1
        call vline
        pop hl
        ld de,40
        add hl,de
        ld a,h
        cp 1
        jr nz,.tk
        ld a,l
        cp 64
        jr c,.tk
        ld ix,gf_sin
        call graph_fn
        ld ix,gf_cos
        call graph_fn
        ld ix,gf_tan
        jp graph_fn

draw_exp:
        ld e,120
        ld a,1
        call hline
        ld hl,16
        ld c,0
        ld e,191
        ld a,1
        call vline
        ld ix,gf_sqrt
        call graph_fn
        ld ix,gf_ln
        call graph_fn
        ld ix,gf_damp
        jp graph_fn

txt_trig:
        db 20,0,"SINE (yellow), COSINE (cyan), TANGENT (white): -2 pi to 2 pi, a point a pixel.",0
        db 0FFh
txt_exp:
        db 20,0,"SQRT X (yellow), LN X (cyan) and EXP(-X/3) SIN 4X (white), X from 0 to 7.6.",0
        db 0FFh
txt_rose:
        db 20,0,"A polar rose, r = 90 SIN 4 THETA, 1440 points.",0
        db 0FFh

; ---- a polar rose: r = 90 sin 4 theta, 1440 points (the same calls, through either back end) ----------
draw_rose:
        call be_reset
        ld hl,0
        ld (g_x),hl
.pt:    ld hl,g_x           ; theta = i * 2 pi / 1440
        call be_push16
        ld a,C_FLTS
        call be_cmd
        ld hl,f_dtheta
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        ld hl,g_th
        call be_popf
        ld hl,g_th          ; r = 90 sin 4 theta
        call be_pushf
        ld hl,f_four
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        ld a,C_SIN
        call be_cmd
        ld hl,f_ninety
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        ld hl,g_r
        call be_popf
        ld hl,g_th          ; x = r cos theta (nothing under the COS: it would be lost)
        call be_pushf
        ld a,C_COS
        call be_cmd
        ld hl,g_r
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        ld a,C_FIXS
        call be_cmd
        ld hl,g_tmp
        call be_pop16
        ld hl,g_th          ; y = r sin theta
        call be_pushf
        ld a,C_SIN
        call be_cmd
        ld hl,g_r
        call be_pushf
        ld a,C_FMUL
        call be_cmd
        ld a,C_FIXS
        call be_cmd
        ld hl,g_tmp2
        call be_pop16
        ld hl,(g_tmp)       ; plot (160 + x, 96 - y), a colour per petal (180 points each)
        ld de,160
        add hl,de
        push hl
        ld hl,96
        ld de,(g_tmp2)
        or a
        sbc hl,de
        ld e,l
        ld hl,(g_x)
        ld c,180
        call div16_8        ; HL = petal number
        ld a,l
.m3:    cp 3
        jr c,.c3
        sub 3
        jr .m3
.c3:    inc a
        pop hl
        call plot
        ld hl,(g_points)
        inc hl
        ld (g_points),hl
        call tick
        call getkey
        cp 1Bh
        jp z,quit
        ld hl,(g_x)
        inc hl
        ld (g_x),hl
        ld de,1440
        or a
        sbc hl,de
        jp c,.pt
        ret

; ---- variables ----------------------------------------------------------------------------------------
pl_col:     db 0
pl_pix:     db 0
pl_byte:    db 0
vl_col:     db 0
g_x:        dw 0
g_prev:     db 0
g_tmp:      dw 0
g_tmp2:     dw 0
g_err:      db 0
g_points:   dw 0
g_th:       ds 4
g_r:        ds 4
g_t1:       ds 4
g_t2:       ds 4
gp_text:    dw 0
gp_draw:    dw 0
gp_chip:    dw 0
gp_z80:     dw 0
gp_ratio:   dw 0
