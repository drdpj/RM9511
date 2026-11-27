-- RM9511 - the AM9511 maths unit on the LINK 480Z's option board
-- Copyright (C) 2026 Daniel Jameson
--
-- This program is free software: you can redistribute it and/or modify
-- it under the terms of the GNU General Public License as published by
-- the Free Software Foundation, either version 3 of the License, or
-- (at your option) any later version.
--
-- This program is distributed in the hope that it will be useful,
-- but WITHOUT ANY WARRANTY; without even the implied warranty of
-- MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
-- GNU General Public License for more details.
--
-- You should have received a copy of the GNU General Public License
-- along with this program.  If not, see <https://www.gnu.org/licenses/>.

-- MAME autoboot script for testing the demo on the rm480z driver.
-- Environment:
--   DEMO_KEYS   "time:key;time:key" (ioport field names; "Shift+name" for shifted keys)
--   DEMO_SNAP   comma-separated emulated times for screen snapshots
--   DEMO_IOTRACE=1  log CPU writes to CTC (20-23), SIO (24-27), control (18-1D) ports
--   DEMO_REGS   comma-separated times at which to print CPU registers
local machine = manager.machine
local cpu = machine.devices[":maincpu"]
local function now() return machine.time:as_double() end

if os.getenv("DEMO_IOTRACE") then
  local io = cpu.spaces["io"]
  demo_tap = io:install_write_tap(0x0000, 0xffff, "demo_w", function(off, data, mask)
    local p = off & 0xff
    if (p >= 0x20 and p <= 0x27) or (p >= 0x19 and p <= 0x1d) then
      print(string.format("%10.6f OUT %04X %02X pc=%04X", now(), off, data, cpu.state["PC"].value))
    end
  end)
end

-- DEMO_HRGCHECK=1: count writes to the HRG data port (3Bh) the real board would not take: memory
-- closed (mode bit 6 set) and not in a line blank. Also counts palette strobes outside frame blank.
hrg_bad, hrg_good, pal_out = 0, 0, 0
if os.getenv("DEMO_HRGCHECK") then
  local io = cpu.spaces["io"]
  local screen = machine.screens[":screen"]
  local open = false
  hrg_tap = io:install_write_tap(0x0000, 0xffff, "hrgcheck", function(off, data, mask)
    local p = off & 0xff
    if p == 0x3a then
      open = (data & 0x40) == 0
      if (data & 0x80) ~= 0 and not screen:vblank() then pal_out = pal_out + 1 end
    elseif p == 0x3b then
      if open or screen:hblank() then hrg_good = hrg_good + 1 else hrg_bad = hrg_bad + 1 end
    end
  end)
end

-- DEMO_PROFILE="t0,t1": count program reads by 16-byte block between emulated times t0 and t1, then
-- print them ("PROF addr count"), for a rough profile.
if os.getenv("DEMO_PROFILE") then
  local t0, t1 = string.match(os.getenv("DEMO_PROFILE"), "([%d%.]+),([%d%.]+)")
  t0, t1 = tonumber(t0), tonumber(t1)
  local counts, on, done = {}, false, false
  local prog = cpu.spaces["program"]
  prof_tap = prog:install_read_tap(0x0000, 0xffff, "prof", function(off, data, mask)
    if on then local k = off >> 4; counts[k] = (counts[k] or 0) + 1 end
  end)
  prof_frame = emu.add_machine_frame_notifier(function()
    local t = machine.time:as_double()
    on = t >= t0 and t < t1
    if t >= t1 and not done then
      done = true
      for k, v in pairs(counts) do print(string.format("PROF %04X %d", k << 4, v)) end
    end
  end)
end

-- DEMO_APU=1: an AM9511A on the option board (28h data, 29h command/status, as RM wired it), emulated
-- here because MAME's rm480z has none. DEMO_APU_MHZ = its clock (default 4, a 9511A-4).
-- Floats: 24-bit normalised mantissa, then sign (bit 7) and 7-bit two's complement exponent. Data is
-- pushed least significant byte first and read most significant first. Busy time is counted in status
-- polls of DEMO_APU_POLL_T T-states each (default 33), since MAME's clock only moves between timeslices.
-- Status: bit 7 busy, 6 sign, 5 zero, 4-1 error (1000 divide by 0, 0100 negative argument, 1100 argument
-- too large, xx10 underflow, xx01 overflow), 0 carry.
if os.getenv("DEMO_APU") then
  local io = cpu.spaces["io"]
  local mhz = tonumber(os.getenv("DEMO_APU_MHZ") or "4")
  local poll_t = tonumber(os.getenv("DEMO_APU_POLL_T") or "33")
  local stk, sp, busy_polls, err, zero = {}, 0, 0, 0, false
  for i = 0, 15 do stk[i] = 0 end
  local function push(b) sp = (sp + 1) % 16; stk[sp] = b & 0xff end
  local function pop() local b = stk[sp]; sp = (sp - 1) % 16; return b end
  local function pushn(v, n) for i = 0, n - 1 do push((v >> (8 * i)) & 0xff) end; zero = (v == 0) end
  local function popn(n, signed)
    local v = 0
    for i = n - 1, 0, -1 do v = v | (pop() << (8 * i)) end
    if signed and v >= (1 << (8 * n - 1)) then v = v - (1 << (8 * n)) end
    return v
  end
  local function popf()
    local b3 = pop(); local b2 = pop(); local b1 = pop(); local b0 = pop()
    local mant = b2 << 16 | b1 << 8 | b0
    if mant & 0x800000 == 0 then return 0.0 end
    local e = b3 & 0x7f
    if e >= 64 then e = e - 128 end
    local v = mant / 16777216.0 * 2.0 ^ e
    if b3 & 0x80 ~= 0 then v = -v end
    return v
  end
  local function pushf(v)
    if v ~= v then v = 0 end
    zero = (v == 0)
    if v == 0 then push(0); push(0); push(0); push(0); return end
    local sign = v < 0 and 0x80 or 0
    v = math.abs(v)
    local e = math.floor(math.log(v, 2)) + 1
    local m = v / 2.0 ^ e
    while m >= 1 do m = m / 2; e = e + 1 end
    while m < 0.5 do m = m * 2; e = e - 1 end
    local mant = math.floor(m * 16777216.0 + 0.5)
    if mant >= 16777216 then mant = mant >> 1; e = e + 1 end
    if e > 63 then err = err | 0x02; e = 63; mant = 0xffffff end
    if e < -64 then err = err | 0x04; zero = true; push(0); push(0); push(0); push(0); return end
    push(mant & 0xff); push(mant >> 8 & 0xff); push(mant >> 16 & 0xff); push(sign | (e & 0x7f))
  end
  local function wrap(v, n)  -- to n-byte two's complement, noting overflow
    local m = 1 << (8 * n)
    local r = v % m
    if v >= m // 2 or v < -(m // 2) then err = err | 0x02 end
    return r
  end
  local function fdiv(a, b) if b == 0 then err = err | 0x10; return a end return a / b end
  local function idiv(a, b) if b == 0 then err = err | 0x10; return a end local q = math.abs(a) // math.abs(b); if (a < 0) ~= (b < 0) then q = -q end return q end
  local function trunc(v) if v < 0 then return -math.floor(-v) end return math.floor(v) end
  local F, S, D = 4, 2, 4
  local cmds = {
    [0x00] = { 4, function() end },
    -- 16-bit fixed
    [0x6c] = { 17, function() local a = popn(S, true); local b = popn(S, true); pushn(wrap(b + a, S), S) end },
    [0x6d] = { 31, function() local a = popn(S, true); local b = popn(S, true); pushn(wrap(b - a, S), S) end },
    [0x6e] = { 89, function() local a = popn(S, true); local b = popn(S, true); pushn((b * a) % 65536, S) end },
    [0x76] = { 89, function() local a = popn(S, true); local b = popn(S, true); pushn(((b * a) >> 16) % 65536, S) end },
    [0x6f] = { 89, function() local a = popn(S, true); local b = popn(S, true); pushn(idiv(b, a) % 65536, S) end },
    -- 32-bit fixed
    [0x2c] = { 21, function() local a = popn(D, true); local b = popn(D, true); pushn(wrap(b + a, D), D) end },
    [0x2d] = { 39, function() local a = popn(D, true); local b = popn(D, true); pushn(wrap(b - a, D), D) end },
    [0x2e] = { 202, function() local a = popn(D, true); local b = popn(D, true); pushn((b * a) % 4294967296, D) end },
    [0x36] = { 200, function() local a = popn(D, true); local b = popn(D, true); pushn(((b * a) >> 32) % 4294967296, D) end },
    [0x2f] = { 203, function() local a = popn(D, true); local b = popn(D, true); pushn(idiv(b, a) % 4294967296, D) end },
    -- floating point
    [0x10] = { 150, function() local a = popf(); local b = popf(); pushf(b + a) end },
    [0x11] = { 160, function() local a = popf(); local b = popf(); pushf(b - a) end },
    [0x12] = { 157, function() local a = popf(); local b = popf(); pushf(b * a) end },
    [0x13] = { 169, function() local a = popf(); local b = popf(); pushf(fdiv(b, a)) end },
    [0x01] = { 798, function() local a = popf(); if a < 0 then err = err | 0x08; a = -a end pushf(math.sqrt(a)) end },
    [0x02] = { 4302, function() pushf(math.sin(popf())) end },
    [0x03] = { 4359, function() pushf(math.cos(popf())) end },
    [0x04] = { 5390, function() pushf(math.tan(popf())) end },
    [0x05] = { 7084, function() local a = popf(); if math.abs(a) > 1 then err = err | 0x18; a = 0 end pushf(math.asin(a)) end },
    [0x06] = { 7294, function() local a = popf(); if math.abs(a) > 1 then err = err | 0x18; a = 1 end pushf(math.acos(a)) end },
    [0x07] = { 5764, function() pushf(math.atan(popf())) end },
    [0x08] = { 5803, function() local a = popf(); if a <= 0 then err = err | 0x08; pushf(0) else pushf(math.log(a, 10)) end end },
    [0x09] = { 5627, function() local a = popf(); if a <= 0 then err = err | 0x08; pushf(0) else pushf(math.log(a)) end end },
    [0x0a] = { 4336, function() local a = popf(); if a > 43.6 then err = err | 0x18; pushf(0) else pushf(math.exp(a)) end end },
    [0x0b] = { 10161, function() local a = popf(); local b = popf(); if b <= 0 then err = err | 0x08; pushf(0) else pushf(b ^ a) end end },
    -- data manipulation
    [0x1f] = { 154, function() local v = trunc(popf()); pushn(wrap(v, S), S) end },
    [0x1e] = { 144, function() local v = trunc(popf()); pushn(wrap(v, D), D) end },
    [0x1d] = { 103, function() pushf(popn(S, true)) end },
    [0x1c] = { 142, function() pushf(popn(D, true)) end },
    [0x74] = { 23, function() pushn(wrap(-popn(S, true), S), S) end },
    [0x34] = { 27, function() pushn(wrap(-popn(D, true), D), D) end },
    [0x15] = { 18, function() pushf(-popf()) end },
    [0x77] = { 16, function() local v = popn(S); pushn(v, S); pushn(v, S) end },
    [0x37] = { 20, function() local v = popn(D); pushn(v, D); pushn(v, D) end },
    [0x17] = { 20, function() local v = popf(); pushf(v); pushf(v) end },
    [0x78] = { 10, function() popn(S) end },
    [0x38] = { 12, function() popn(D) end },
    [0x18] = { 12, function() popf() end },
    [0x79] = { 18, function() local a = popn(S); local b = popn(S); pushn(a, S); pushn(b, S) end },
    [0x39] = { 26, function() local a = popn(D); local b = popn(D); pushn(a, D); pushn(b, D) end },
    [0x19] = { 26, function() local a = popf(); local b = popf(); pushf(a); pushf(b) end },
    [0x1a] = { 16, function() pushf(math.pi) end },
  }
  apu_cmds, apu_bad = 0, 0
  apu_wtap = io:install_write_tap(0x0000, 0xffff, "apu_w", function(off, data, mask)
    local p = off & 0xff
    if p ~= 0x28 and p ~= 0x29 then return end
    if busy_polls > 0 then apu_bad = apu_bad + 1 end   -- the real chip would PAUSE the CPU here
    if p == 0x28 then push(data) return end
    local c = cmds[data & 0x7f]
    err = 0
    if c then c[2]() else print(string.format("APU: unknown command %02X", data)) end
    -- the derived functions (SQRT .. PWR) use the stack below their result as working space, as the
    -- real chip does: trash it, so code that leaves values there shows up here too
    local code = data & 0x7f
    if code >= 0x01 and code <= 0x0b then
      for i = 4, 15 do stk[(sp - i) % 16] = 0x55 end
    end
    apu_cmds = apu_cmds + 1
    busy_polls = math.ceil((c and c[1] or 100) * (4.0 / mhz) / poll_t)
  end)
  apu_rtap = io:install_read_tap(0x0000, 0xffff, "apu_r", function(off, data, mask)
    local p = off & 0xff
    if p == 0x29 then
      local st = err
      if busy_polls > 0 then st = st | 0x80; busy_polls = busy_polls - 1 end
      if stk[sp] & 0x80 ~= 0 then st = st | 0x40 end
      if zero then st = st | 0x20 end
      return st
    elseif p == 0x28 then
      if busy_polls > 0 then apu_bad = apu_bad + 1 end
      return pop()
    end
  end)
end

local fields = {}
for _, port in pairs(machine.ioport.ports) do
  for name, f in pairs(port.fields) do fields[name] = f end
end

local keys = {}
for t, k in string.gmatch((os.getenv("DEMO_KEYS") or "") .. ";0:", "([%d%.]+):(.-);%f[%d]") do
  keys[#keys + 1] = { tonumber(t), k }
end
local snaps = {}
for t in string.gmatch(os.getenv("DEMO_SNAP") or "", "[%d%.]+") do snaps[#snaps + 1] = tonumber(t) end
local regs = {}
for t in string.gmatch(os.getenv("DEMO_REGS") or "", "[%d%.]+") do regs[#regs + 1] = tonumber(t) end

local SHIFT_LEAD = 0.05
local ki, si, ri, held, release_at, pending, press_at = 1, 1, 1, nil, 0, nil, 0
demo_frame = emu.add_machine_frame_notifier(function()
  local t = now()
  if pending and t > press_at then
    pending:set_value(1); table.insert(held, pending); pending = nil
  end
  if held and not pending and t > release_at then
    for _, f in ipairs(held) do f:set_value(0) end
    held = nil
  end
  local k = keys[ki]
  if not held and k and t > k[1] then
    local name, shift = k[2], false
    if name:sub(1, 6) == "Shift+" then name, shift = name:sub(7), true end
    local f = fields[name]
    if f then
      if shift then
        fields["Shift"]:set_value(1)
        held, pending, press_at = { fields["Shift"] }, f, t + SHIFT_LEAD
        release_at = press_at + 0.1
      else
        f:set_value(1); held = { f }; release_at = t + 0.1
      end
    else
      print("harness: no such key '" .. k[2] .. "'")
    end
    ki = ki + 1
  end
  if os.getenv("DEMO_HRGCHECK") and math.floor(t) % 5 == 0 and math.floor(t) ~= (hrg_last or -1) then
    hrg_last = math.floor(t)
    print(string.format("%10.6f DBG hrg good=%d bad=%d palette-outside-blank=%d", t, hrg_good, hrg_bad, pal_out))
    if apu_cmds then print(string.format("%10.6f DBG apu commands=%d accesses-while-busy=%d", t, apu_cmds, apu_bad)) end
  end
  local watch = os.getenv("DEMO_WATCH")   -- hex address of a byte; report its longest run unchanged
  if watch then
    local v = cpu.spaces["program"]:read_u8(tonumber(watch, 16))
    if v == (w_last or -1) then w_run = (w_run or 0) + 1 else w_run = 0 end
    w_last = v
    w_max = math.max(w_max or 0, w_run)
    local sec = math.floor(t / 5)
    if sec ~= (w_sec or sec) then
      print(string.format("%10.6f DBG stall max %d frames", t, w_max))
      w_max = 0
    end
    w_sec = sec
  end
  if snaps[si] and t > snaps[si] then machine.video:snapshot(); si = si + 1 end
  if regs[ri] and t > regs[ri] then
    local s = cpu.state
    print(string.format("%10.6f REGS PC=%04X SP=%04X I=%02X IFF1=%d IM=%d AF=%04X BC=%04X DE=%04X HL=%04X",
      t, s["PC"].value, s["SP"].value, s["I"].value, s["IFF1"].value, s["IM"].value,
      s["AF"].value, s["BC"].value, s["DE"].value, s["HL"].value))
    local mem = cpu.spaces["program"]
    print(string.format("%10.6f MEM bdos=%04X wboot=%04X", t, mem:read_u16(6), mem:read_u16(1)))
    for name, addr in string.gmatch(os.getenv("DEMO_PEEK") or "", "([%w_]+)=(%x+)") do
      print(string.format("%10.6f DBG %s=%04X", t, name, mem:read_u16(tonumber(addr, 16))))
    end
    local dump = os.getenv("DEMO_DUMP")
    if dump then
      local a, n = string.match(dump, "(%x+),(%d+)")
      a = tonumber(a, 16)
      local out = {}
      for i = 0, tonumber(n) - 1 do out[#out + 1] = string.format("%02X", mem:read_u8(a + i)) end
      print(string.format("%10.6f DBG dump %04X: %s", t, a, table.concat(out, " ")))
    end
    ri = ri + 1
  end
end)
