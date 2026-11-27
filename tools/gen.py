#!/usr/bin/env python3
# RM9511 - the AM9511 maths unit on the LINK 480Z's option board
# Copyright (C) 2026 Daniel Jameson
#
# This program is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# You should have received a copy of the GNU General Public License
# along with this program.  If not, see <https://www.gnu.org/licenses/>.

"""Generate build/gen.inc for APU.COM: the AM9511 test tables, expected results and constants."""
import math
import sys
from pathlib import Path

OUT = Path(sys.argv[1] if len(sys.argv) > 1 else "build")
OUT.mkdir(exist_ok=True)
out = []

CMD = {  # AM9511A command codes
    "SADD": 0x6C, "SSUB": 0x6D, "SMUL": 0x6E, "SMUU": 0x76, "SDIV": 0x6F,
    "DADD": 0x2C, "DSUB": 0x2D, "DMUL": 0x2E, "DMUU": 0x36, "DDIV": 0x2F,
    "FADD": 0x10, "FSUB": 0x11, "FMUL": 0x12, "FDIV": 0x13,
    "SQRT": 0x01, "SIN": 0x02, "COS": 0x03, "TAN": 0x04, "ASIN": 0x05, "ACOS": 0x06, "ATAN": 0x07,
    "LOG": 0x08, "LN": 0x09, "EXP": 0x0A, "PWR": 0x0B,
    "NOP": 0x00, "FIXS": 0x1F, "FIXD": 0x1E, "FLTS": 0x1D, "FLTD": 0x1C,
    "CHSS": 0x74, "CHSD": 0x34, "CHSF": 0x15, "PTOS": 0x77, "PTOD": 0x37, "PTOF": 0x17,
    "POPS": 0x78, "POPD": 0x38, "POPF": 0x18, "XCHS": 0x79, "XCHD": 0x39, "XCHF": 0x19, "PUPI": 0x1A,
}


def am_float(v):
    """AM9511 32-bit float in push order (least significant byte first)."""
    if v == 0:
        return [0, 0, 0, 0]
    sign = 0x80 if v < 0 else 0
    m, e = math.frexp(abs(v))
    mant = int(m * (1 << 24) + 0.5)
    if mant >= 1 << 24:
        mant >>= 1
        e += 1
    assert -64 <= e <= 63, v
    return [mant & 0xFF, (mant >> 8) & 0xFF, mant >> 16, sign | (e & 0x7F)]


def from_am(b):
    mant = b[2] << 16 | b[1] << 8 | b[0]
    if not mant & 0x800000:
        return 0.0
    e = b[3] & 0x7F
    if e >= 64:
        e -= 128
    v = mant / (1 << 24) * 2.0 ** e
    return -v if b[3] & 0x80 else v


def fmt_float(v):
    """Exactly the layout the Z80 printer uses: 7 significant digits, fixed for 1e-3..1e7, else d.ddddddE+nn."""
    if v == 0:
        return "0"
    s = "-" if v < 0 else ""
    a = abs(v)
    e = math.floor(math.log10(a))
    m = a / 10 ** e
    if m >= 10:
        m /= 10
        e += 1
    if m < 1:
        m *= 10
        e -= 1
    m += 5e-7
    if m >= 10:
        m /= 10
        e += 1
    digits = str(int(m * 1e6)).rjust(7, "0")[:7]
    if -3 <= e <= 6:
        if e < 0:
            return s + "0." + "0" * (-e - 1) + digits
        return s + digits[:e + 1] + ("." + digits[e + 1:] if e < 6 else "")
    return s + digits[0] + "." + digits[1:] + "E" + ("-" if e < 0 else "+") + str(abs(e)).rjust(2, "0")


def db(label, data):
    if label:
        out.append(f"{label}:")
    data = list(data)
    for i in range(0, len(data), 16):
        out.append("        db " + ",".join(str(v & 0xFF) for v in data[i:i + 16]))


def text(label, s):
    out.append(f'{label}: db "{s}",0' if s else f"{label}: db 0")


# Operand kinds: F float, S 16-bit, D 32-bit. Result kinds the same, or "" for none.
F, S, D = 1, 2, 3


def operand(kind, v):
    if kind == F:
        return [F] + am_float(v)
    if kind == S:
        return [S, v & 0xFF, (v >> 8) & 0xFF]
    return [D] + [(v >> (8 * i)) & 0xFF for i in range(4)]


n_str = 0


def page(label, tests):
    """tests: (label, [(kind, value)...], [command...], result kind, exact value or None)"""
    global n_str
    out.append(f"{label}:")
    out.append(f"        db {len(tests)}")
    strings = []
    for name, ops, cmds, rkind, exact in tests:
        n_str += 1
        lab, ex = f"ts{n_str}", f"te{n_str}"
        out.append(f"        dw {lab}, {ex}")
        flat = []
        for k, v in ops:
            flat += operand(k, v)
        out.append(f"        db {len(ops)}" + "".join(f",{b}" for b in flat))
        cb = []
        for c in cmds:  # a float in the list is pushed there (0FFh + 4 bytes)
            cb += [0xFF] + am_float(c) if isinstance(c, float) else [CMD[c]]
        out.append(f"        db {len(cmds)}," + ",".join(str(b) for b in cb))
        out.append(f"        db {rkind}")
        if exact is None:
            es = ""
        elif rkind == F:
            # what the exact answer looks like after rounding to the chip's 24-bit mantissa
            es = fmt_float(exact)
        else:
            es = str(exact)
        strings.append((lab, name))
        strings.append((ex, es))
    for lab, s in strings:
        text(lab, s)


pi = math.pi
page("page_arith_t", [
    ("FADD    1.5 + 2.25", [(F, 1.5), (F, 2.25)], ["FADD"], F, 3.75),
    ("FSUB    100 - 0.001", [(F, 100), (F, 0.001)], ["FSUB"], F, 99.999),
    ("FMUL    3.141593 x 2", [(F, pi), (F, 2)], ["FMUL"], F, 2 * pi),
    ("FDIV    1 / 3", [(F, 1), (F, 3)], ["FDIV"], F, 1 / 3),
    ("FDIV    22 / 7", [(F, 22), (F, 7)], ["FDIV"], F, 22 / 7),
    ("FMUL    1.0E+15 x 1.0E+3", [(F, 1e15), (F, 1e3)], ["FMUL"], F, 1e18),
    ("SADD    12345 + 20000", [(S, 12345), (S, 20000)], ["SADD"], S, 32345),
    ("SMUL    300 x 200 (low)", [(S, 300), (S, 200)], ["SMUL"], S, (300 * 200) - 65536),
    ("SMUU    300 x 200 (high)", [(S, 300), (S, 200)], ["SMUU"], S, (300 * 200) >> 16),
    ("SDIV    -32000 / 7", [(S, -32000), (S, 7)], ["SDIV"], S, -4571),
    ("DMUL    123456 x 789", [(D, 123456), (D, 789)], ["DMUL"], D, 123456 * 789),
    ("DDIV    2000000000 / 3", [(D, 2000000000), (D, 3)], ["DDIV"], D, 666666666),
    ("FLTD    123456789 to float", [(D, 123456789)], ["FLTD"], F, 123456789),
    ("FIXS    -2.75 to integer", [(F, -2.75)], ["FIXS"], S, -2),
    ("PUPI    pi", [], ["PUPI"], F, pi),
])
page("page_func_t", [
    ("SQRT    2", [(F, 2)], ["SQRT"], F, math.sqrt(2)),
    ("SIN     pi/6", [(F, pi / 6)], ["SIN"], F, 0.5),
    ("COS     pi/3", [(F, pi / 3)], ["COS"], F, 0.5),
    ("TAN     pi/4", [(F, pi / 4)], ["TAN"], F, 1.0),
    ("ASIN    1, x2", [(F, 1)], ["ASIN", 2.0, "FMUL"], F, pi),
    ("ACOS    -1", [(F, -1)], ["ACOS"], F, pi),
    ("ATAN    1, x4", [(F, 1)], ["ATAN", 4.0, "FMUL"], F, pi),
    ("LOG     1000", [(F, 1000)], ["LOG"], F, 3.0),
    ("LN      10", [(F, 10)], ["LN"], F, math.log(10)),
    ("EXP     1", [(F, 1)], ["EXP"], F, math.e),
    ("EXP     -10", [(F, -10)], ["EXP"], F, math.exp(-10)),
    ("PWR     2 ^ 0.5", [(F, 2), (F, 0.5)], ["PWR"], F, math.sqrt(2)),
    ("PWR     1.0001 ^ 10000", [(F, 1.0001), (F, 10000)], ["PWR"], F, 1.0001 ** 10000),
    ("SQRT    2, squared", [(F, 2)], ["SQRT", "PTOF", "FMUL"], F, 2.0),
    ("PWR     PI ^ E", [(F, pi), (F, math.e)], ["PWR"], F, pi ** math.e),
])
page("page_err_t", [
    ("SQRT    -1", [(F, -1)], ["SQRT"], F, None),
    ("LN      0", [(F, 0)], ["LN"], F, None),
    ("FDIV    1 / 0", [(F, 1), (F, 0)], ["FDIV"], F, None),
    ("SDIV    5 / 0", [(S, 5), (S, 0)], ["SDIV"], S, None),
    ("ASIN    2", [(F, 2)], ["ASIN"], F, None),
    ("EXP     100", [(F, 100)], ["EXP"], F, None),
    ("FMUL    1E+18 x 1E+3", [(F, 1e18), (F, 1e3)], ["FMUL"], F, None),
    ("FMUL    1E-18 x 1E-3", [(F, 1e-18), (F, 1e-3)], ["FMUL"], F, None),
    ("SADD    30000 + 30000", [(S, 30000), (S, 30000)], ["SADD"], S, None),
    ("FSUB    1 - 1 (zero)", [(F, 1), (F, 1)], ["FSUB"], F, 0.0),
    ("CHSF    5 (sign)", [(F, 5)], ["CHSF"], F, -5.0),
])
# fix up the entries whose exact values are simplest written after the fact
out_text = "\n".join(out)

# speed page: one command each, timed on its own
speed = [("SADD", [(S, 1000), (S, 2000)], S), ("SMUL", [(S, 300), (S, 200)], S),
         ("SDIV", [(S, 30000), (S, 7)], S), ("DADD", [(D, 100000), (D, 2)], D),
         ("DMUL", [(D, 12345), (D, 6789)], D), ("DDIV", [(D, 10 ** 9), (D, 7)], D),
         ("FADD", [(F, 1.5), (F, 2.25)], F), ("FMUL", [(F, 1.5), (F, 2.25)], F),
         ("FDIV", [(F, 1.5), (F, 2.25)], F), ("SQRT", [(F, 2)], F), ("SIN", [(F, 0.5)], F),
         ("COS", [(F, 0.5)], F), ("TAN", [(F, 0.5)], F), ("ASIN", [(F, 0.5)], F),
         ("ACOS", [(F, 0.5)], F), ("ATAN", [(F, 0.5)], F), ("LOG", [(F, 2)], F), ("LN", [(F, 2)], F),
         ("EXP", [(F, 0.5)], F), ("PWR", [(F, 2), (F, 0.5)], F), ("FLTS", [(S, 1234)], F),
         ("FIXS", [(F, 1234.5)], S)]
out.append("page_speed_t:")
out.append(f"        db {len(speed)}")
for name, ops, rk in speed:
    flat = []
    for k, v in ops:
        flat += operand(k, v)
    out.append(f'        db "{name:<4s}",{len(ops)}' + "".join(f",{b}" for b in flat) + f",{CMD[name]},{rk}")

# constants
for name, v in (("f_one5", 1.5), ("f_three", 3.0), ("f_two", 2.0), ("f_ten", 10.0), ("f_one", 1.0),
                ("f_round", 5e-7), ("f_tenth", 0.1)):
    db(name, am_float(v))
out.append(f"SQRT_CYCLES equ 798         ; datasheet: 782-814 clocks")

# graph descriptors: dw x origin; db y origin, colour; x scale, y scale (floats); program, G_END
G_PUSH, G_END = 0xFF, 0xFE
GOPS = {"T1>": 0xFD, ">T1": 0xFC, "T2>": 0xFB, ">T2": 0xFA}


def graph(label, x0, y0, colour, xs, ys, prog):
    data = [x0 & 0xFF, x0 >> 8, y0, colour] + am_float(xs) + am_float(ys)
    for p in prog:
        if isinstance(p, float):
            data += [G_PUSH] + am_float(p)
        elif p in GOPS:
            data.append(GOPS[p])
        else:
            data.append(CMD[p])
    data.append(G_END)
    db(label, data)


graph("gf_sin", 160, 96, 2, 2 * math.pi / 160, 40.0, ["SIN"])
graph("gf_cos", 160, 96, 3, 2 * math.pi / 160, 40.0, ["COS"])
graph("gf_tan", 160, 96, 1, 2 * math.pi / 160, 40.0, ["TAN"])
graph("gf_sqrt", 16, 120, 2, 0.025, 40.0, ["SQRT"])
graph("gf_ln", 16, 120, 3, 0.025, 40.0, ["LN"])
# the derived functions use the stack below them as working space, so values to keep go to RAM:
# T1/T2 pop to and push from the Z80's memory
graph("gf_damp", 16, 120, 1, 0.025, 40.0,
      ["PTOF", "T1>", 4.0, "FMUL", "SIN", "T2>", ">T1", -1 / 3, "FMUL", "EXP", ">T2", "FMUL"])
for name, v in (("f_dtheta", 2 * math.pi / 1440), ("f_four", 4.0), ("f_ninety", 90.0),
                ("f_cal_k", 79872 / (3 * 65536)), ("f_22_26", 22 / 26), ("f_quarter", 0.25),
                ("f_64", 64.0), ("f_16", 16.0)):
    db(name, am_float(v))

# ---- the Z80's own floating point (src/softfp.asm): constants and polynomial coefficients (Horner,
# highest power first)
for name, v in (("sc_halfpi", math.pi / 2), ("sc_2pi_inv", 2 / math.pi), ("sc_half", 0.5), ("sc_mhalf", -0.5),
                ("sc_one", 1.0), ("sc_ln2", math.log(2)), ("sc_log2e", 1 / math.log(2)),
                ("sq_k1", 0.59016), ("sq_k0", 0.41731)):
    db(name, am_float(v))
for name, coeffs in (("sin_poly", [-1 / 5040, 1 / 120, -1 / 6, 1.0]),
                     ("cos_poly", [1 / 40320, -1 / 720, 1 / 24, -1 / 2, 1.0]),
                     ("ln_poly", [1 / 7, 1 / 5, 1 / 3, 1.0]),
                     ("exp_poly", [1 / 5040, 1 / 720, 1 / 120, 1 / 24, 1 / 6, 1 / 2, 1.0, 1.0])):
    out.append(f"{name}:")
    for c in coeffs:
        db(None, am_float(c))


# ---- the explanation pages: the programs as listings
def fnum(v):
    return f"{v:.6g}"


def L(op, note=""):
    return f"{op:<12}{note}".rstrip()


def listing(prog):
    lines = []
    for p in prog:
        if isinstance(p, float):
            lines.append(L(f"PUSH {fnum(p)}"))
        elif p in ("T1>", "T2>"):
            lines.append(L(f"POP -> {p[:2]}", "to the Z80"))
        elif p in (">T1", ">T2"):
            lines.append(L(f"PUSH {p[1:]}", "back"))
        elif p == "PTOF":
            lines.append(L("PTOF", "copy x"))
        else:
            lines.append(L(p))
    return lines


def start(x0, xs):
    return [L(f"PUSH x-{x0}", "2 bytes"), L("FLTS", "to float"), L(f"PUSH {fnum(xs)}"), L("FMUL")]


def finish(ys):
    return [L(f"PUSH {fnum(ys)}"), L("FMUL"), L("FIXS", "to integer"), L("POP -> y", "2 bytes")]


def expl(label, cols, notes):
    out.append(f"{label}:")
    for i, (title, lines) in enumerate(cols):
        col = 2 + 26 * i
        out.append(f'        db 3,{col},"{title}",0')
        for r, t in enumerate(lines):
            assert len(t) <= 24, t
            out.append(f'        db {5 + r},{col},"{t}",0')
    for r, t in enumerate(notes):
        assert 2 + len(t) <= 80, t
        out.append(f'        db {20 + r},2,"{t}",0')
    out.append("        db 0FFh")


TRIG_XS = 2 * math.pi / 160
expl("expl_trig", [("SINE", start(160, TRIG_XS) + ["SIN"] + finish(40.0)),
                   ("COSINE", start(160, TRIG_XS) + ["COS"] + finish(40.0)),
                   ("TANGENT", start(160, TRIG_XS) + ["TAN"] + finish(40.0))],
     ["For each x from 0 to 319: a float goes to the chip as 4 bytes, an integer 2.",
      "The chip draws it, then the Z80 does the same steps with its own routines."])
DAMP = [4.0, "FMUL", "SIN", "T2>", ">T1", -1 / 3, "FMUL", "EXP", ">T2", "FMUL"]
expl("expl_exp", [("SQUARE ROOT", start(16, 0.025) + ["SQRT"] + finish(40.0)),
                  ("NATURAL LOG", ["(the same start)", "LN", "(the same finish)"]),
                  ("EXP(-X/3) SIN 4X", ["(the same start)"] + listing(["PTOF", "T1>"])
                   + listing(DAMP) + ["(the same finish)"])],
     ["SIN and EXP use the chip's stack below their argument as working space, so",
      "values to keep wait in the Z80's memory (T1, T2) and are pushed back after."])
expl("expl_rose", [("THETA AND R", [L("PUSH i", "2 bytes"), L("FLTS"), L("PUSH 2pi/1440"), L("FMUL"),
                                    L("POP -> theta"), L("PUSH theta"), L("PUSH 4"), L("FMUL"), L("SIN"),
                                    L("PUSH 90"), L("FMUL"), L("POP -> r")]),
                   ("X = R COS THETA", [L("PUSH theta"), L("COS"), L("PUSH r"), L("FMUL"), L("FIXS"),
                                        L("POP -> x", "2 bytes")]),
                   ("Y = R SIN THETA", [L("PUSH theta"), L("SIN"), L("PUSH r"), L("FMUL"), L("FIXS"),
                                        L("POP -> y", "2 bytes")])],
     ["For each of 1440 points: three trig functions, five multiplies, two FIXS, and",
      "46 bytes through the data port. Then the Z80 alone does the same."])

# Mandelbrot: 80 x 48 cells over the whole set, the same c values for all three methods
MB_W, MB_H, MB_STEP, MB_X0, MB_Y0 = 80, 48, 0.04, -2.2, -0.94
out.append(f"MB_W equ {MB_W}")
out.append(f"MB_H equ {MB_H}")
out.append("mb_cxf:")
for c in range(MB_W):
    db(None, am_float(MB_X0 + c * MB_STEP))
out.append("mb_cyf:")
for r in range(MB_H):
    db(None, am_float(MB_Y0 + r * MB_STEP))
out.append("mb_cxi:")  # 4.12 fixed point
for c in range(MB_W):
    v = round((MB_X0 + c * MB_STEP) * 4096) & 0xFFFF
    db(None, [v & 0xFF, v >> 8])
out.append("mb_cyi:")
for r in range(MB_H):
    v = round((MB_Y0 + r * MB_STEP) * 4096) & 0xFFFF
    db(None, [v & 0xFF, v >> 8])

# High-resolution mono Mandelbrot: 640 x 192, one bit a pixel. Pixels are half as wide as they are
# tall, so the x step is half the y step. The top half is computed and mirrored. For each row, the
# columns inside the main cardioid and the period-2 bulb (which would run to the iteration limit)
# are given, so they can be filled without iterating.
HX0, HSTEPX, HSTEPY = -2.2, 0.005, 0.01
out.append("mbh_cx:")
for px in range(640):
    v = round((HX0 + (px + 0.5) * HSTEPX) * 4096) & 0xFFFF
    db(None, [v & 0xFF, v >> 8])
out.append("mbh_cy:")
rows_in = []
for r in range(96):
    y = -0.96 + (r + 0.5) * HSTEPY
    v = round(y * 4096) & 0xFFFF
    db(None, [v & 0xFF, v >> 8])


def inside_interval(test, y):
    cols = [px for px in range(640) if test(HX0 + (px + 0.5) * HSTEPX, y)]
    if len(cols) < 3:
        return 0xFFFF, 0
    return cols[0] + 1, cols[-1] - 1  # a pixel's margin each side


def cardioid(x, y):
    q = (x - 0.25) ** 2 + y * y
    return q * (q + (x - 0.25)) < 0.25 * y * y


def bulb(x, y):
    return (x + 1) ** 2 + y * y < 1 / 16


out.append("mbh_in:")  # per row: cardioid first, last; bulb first, last (pixels; first FFFFh = none)
for r in range(96):
    y = -0.96 + (r + 0.5) * HSTEPY
    a0, a1 = inside_interval(cardioid, y)
    b0, b1 = inside_interval(bulb, y)
    db(None, [a0 & 0xFF, a0 >> 8, a1 & 0xFF, a1 >> 8, b0 & 0xFF, b0 >> 8, b1 & 0xFF, b1 >> 8])

(OUT / "gen.inc").write_text("; generated by tools/gen.py - do not edit\n" + "\n".join(out) + "\n")
print(f"{OUT}/gen.inc: {len(out)} lines")
