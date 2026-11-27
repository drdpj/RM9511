# APU.COM — the AM9511 on the LINK 480Z

A CP/M program that shows what the AM9511 arithmetic processor on the 480Z's option board can do. SPACE or
RETURN moves to the next page and ESC returns to CP/M. Without a chip it says so and goes back to CP/M.

Pages:
1. **What it is:** the chip, how it is wired, and its clock, measured from 64 timed square roots.
2. **Basic arithmetic:** float and 16/32-bit integer add, subtract, multiply and divide, conversions and pi.
3. **Built-in functions:** square root, the trig and inverse trig functions, log, ln, e^x, powers and identities.
4. **The status register:** deliberate errors (square root of −1, divide by zero, overflow, underflow and so on),
   decoded.

   Pages 2–4 show, for each line, the chip's answer, the exact answer, the time and the status.
5. **Speed:** each command's time and rate. Then a one-second race of 16×16 multiplies, the chip (transfers
   included) against the Z80's shift-and-add.
6. **Graphs** (HRG 320x192, 4 colours): sine, cosine and tangent; square root, ln and a damped sine; a
   1440-point polar rose. For each, three steps:
   - A page lists the program sent to the chip for every point, step by step.
   - The chip draws the graph.
   - The Z80 draws it again on its own, running the same program through its own floating-point routines
     (`src/softfp.asm`).

   Both are timed, and the page shows how many times as long the Z80 takes. Points the maths flags as errors
   are skipped.
7. **Mandelbrot, three ways** (160x96, 16 colours): the same picture with the chip in floating point, the chip
   in 16-bit fixed point, and the Z80 alone. A summary page compares their times.
8. **Mandelbrot, high resolution** (640x192 mono): the chip in fixed point, mirrored top to bottom, with the
   main cardioid and bulb filled from a table. It takes about 2½ minutes in MAME.

## How it talks to the chip

From the service manual's option board sheet:
- **Ports:** the 9511 is at 28h (data) and 29h (command/status). A2 chooses between it and the option CTC.
- **Clock:** link L1 selects 2 or 4 MHz.
- **PAUSE:** the chip's PAUSE drives the Z80's WAIT, so every data or command access first polls the busy bit
  (status bit 7). Reading the status is always allowed.
- **Data:** operands go onto the chip's stack least significant byte first and come back most significant first.
- **Stack:** the derived functions (square root, trig, logs, powers) use the chip's stack below their argument
  as working space, and whatever is there is lost. The real chip showed this, so values to keep go back to
  the Z80's memory first, and the emulator trashes the stack the same way.
- **Timing:** times are counted in busy polls. The program measures how long a poll really takes at start-up,
  because the 480Z adds wait states to I/O on the option board. It times loops with and without an `IN`
  against CTC channel 3, which counts frame blanks; the same channel also times the graphs and the
  Mandelbrot.

The graphics follow the HRG board's rule that the CPU may only write while the memory is open or during
blanking. Writes are queued and sent in frame blanks with the memory open.

## Building and testing

```
make            # build/APU.COM and build/apu.imd (the CP/M 2.2F system disc with APU.COM)
```

You need Python 3, [sjasmplus](https://github.com/z00m128/sjasmplus) (`SJASM`, default `sjasmplus` on
the PATH) and [cpmdw](https://github.com/drdpj/DiskWranglerCore). `SYSDISK` must name an RM CP/M 2.2F
system disc image of your own, which is copied, never changed. Either can be set in a `local.mk`.
`tools/gen.py` makes the test tables, the exact answers, the constants, the polynomial coefficients for the
Z80's own routines, the program listings and the Mandelbrot tables.

`tools/mametest.py` runs the disc in MAME's `rm480z`, headless, typing a command and taking snapshots. MAME has
no AM9511, so `DEMO_APU=1` makes `tools/harness.lua` emulate one:
- The whole command set, the status flags and errors, and datasheet timings are covered.
- `DEMO_APU_MHZ` sets the clock (default 4). The busy time is counted in status polls, because MAME's clock
  only moves between CPU timeslices.
- `DEMO_HRGCHECK=1` counts any graphics write the real board would refuse.

## Licence

GPL-3.0-or-later: see `LICENSE`. No Research Machines software or ROM contents are included;
the system disc and MAME's ROMs are your own.
