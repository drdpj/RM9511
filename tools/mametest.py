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

"""Run the rm480z in MAME headless: boot CP/M from a disc image, type a command, take snapshots.

usage: mametest.py IMAGE OUTDIR --cmd "DEMO" --snap 20,25 [--seconds 30] [--wav out.wav] [--regs 20,21]
                   [--iotrace] [--keys "t:key;..."] [--window] [--throttle]
Environment: RM480Z_MAME (a MAME with the rm480z driver; default: mame on the PATH) and RM480Z_ROMS
(its rompath, holding rm480z.zip; default: roms). Either may also be set in local.env (KEY=value lines).
"""
import argparse
import os
import shutil
import subprocess
from pathlib import Path

HERE = Path(__file__).resolve().parent
KEYNAME = {c: f"{c} {c.upper()}" for c in "abcdefghijklmnopqrstuvwxyz"}
KEYNAME.update({"0": "0 _", "1": "1 !", "2": '2 "', "3": "3 #", "4": "4 $", "5": "5 %", "6": "6 &", "7": "7 '",
                "8": "8 (", "9": "9 )", " ": "Space", ".": ". >", "\n": "Carriage Return", ":": ": *"})


def keys_for(text, t0, step=0.35):
    out, t = [], t0
    for ch in text:
        out.append(f"{t:.2f}:{KEYNAME[ch.lower()]}")
        t += step
    return out, t


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("image")
    ap.add_argument("outdir")
    ap.add_argument("--cmd", default="")
    ap.add_argument("--at", type=float, default=11.0, help="when to start typing (CP/M prompt is up by ~10 s)")
    ap.add_argument("--snap", default="")
    ap.add_argument("--seconds", type=float, default=30)
    ap.add_argument("--wav")
    ap.add_argument("--regs", default="")
    ap.add_argument("--iotrace", action="store_true")
    ap.add_argument("--keys", default="", help="extra raw key events")
    ap.add_argument("--window", action="store_true", help="show MAME on screen, with sound, at real speed")
    ap.add_argument("--peek", default="", help="comma-separated symbols from build/apu.sym to print (16-bit)")
    a = ap.parse_args()

    local = {}
    lf = HERE.parent / "local.env"
    if lf.exists():
        for line in lf.read_text().splitlines():
            if "=" in line and not line.lstrip().startswith("#"):
                k, v = line.split("=", 1)
                local[k.strip()] = v.strip()
    mame = os.environ.get("RM480Z_MAME", local.get("RM480Z_MAME", "mame"))
    roms = os.environ.get("RM480Z_ROMS", local.get("RM480Z_ROMS", "roms"))
    out = Path(a.outdir)
    if out.exists():
        shutil.rmtree(out)
    out.mkdir(parents=True)
    img = out / ("a" + Path(a.image).suffix.lower())
    shutil.copyfile(a.image, img)  # MAME writes to its images: never hand it the original
    img.chmod(0o644)

    keys = ["2.0:b B"]
    if a.cmd:
        k, _ = keys_for(a.cmd + "\n", a.at)
        keys += k
    if a.keys:
        keys += a.keys.split(";")
    syms = {}
    symf = HERE.parent / "build" / "apu.sym"
    if symf.exists():
        for line in symf.read_text().splitlines():  # sjasmplus: "name: EQU 0x00001234"
            parts = line.split()
            if len(parts) == 3 and parts[1] == "EQU":
                syms[parts[0].rstrip(":")] = "%04X" % (int(parts[2], 16) & 0xFFFF)
    peek = ",".join(f"{s}={syms[s]}" for s in a.peek.split(",") if s)
    env = dict(os.environ, DEMO_KEYS=";".join(keys), DEMO_SNAP=a.snap, DEMO_REGS=a.regs, DEMO_PEEK=peek)
    if a.iotrace:
        env["DEMO_IOTRACE"] = "1"
    args = [mame, "rm480z", "-rompath", roms, "-flop1", str(img.resolve()),
            "-autoboot_script", str(HERE / "harness.lua"), "-skip_gameinfo"]
    if a.window:
        args += ["-window", "-nomax"]
    else:
        env.update(SDL_VIDEODRIVER="dummy", SDL_AUDIODRIVER="dummy")
        args += ["-video", "none", "-nothrottle", "-seconds_to_run", f"{a.seconds:g}"]
        args += ["-sound", "none"]  # -wavwrite still records
    if a.wav:
        args += ["-wavwrite", str(Path(a.wav).resolve())]
    r = subprocess.run(args, cwd=out, env=env, capture_output=not a.window, text=True,
                       timeout=None if a.window else 1800)
    if not a.window:
        (out / "mame.log").write_text(r.stdout + r.stderr)
        print("\n".join(l for l in r.stdout.splitlines() if any(k in l for k in ("REGS", "MEM", "OUT", "harness", "DBG")))[-4000:])
    snaps = sorted((out / "snap" / "rm480z").glob("*.png")) if (out / "snap").exists() else []
    for s in snaps:
        print(s)


if __name__ == "__main__":
    main()
