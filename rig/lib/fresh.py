"""Puts onPC back to the show saved after the first patch, with no question open and our link answering."""
import json
import time

from rigctl import lua, Hung
from td import connect

TEXTS = """
local out = {}
local function walk(h, d) if d > 9 or #out > 60 then return end for _, c in ipairs(h:UIChildren() or {}) do local ok, t = pcall(function() return c.Text end) if ok and t and t ~= '' then out[#out + 1] = c:GetClass() .. ': ' .. tostring(t) end walk(c, d + 1) end end
local m = GetTopModal() if not m then return 'none' end walk(m, 0) return out"""
PRESS = """
local hit
local function walk(h, d) if d > 9 then return end for _, c in ipairs(h:UIChildren() or {}) do if c:GetClass() == 'Button' and c.Text == '%s' then hit = c end walk(c, d + 1) end end
local m = GetTopModal() if not m then return 'no question' end walk(m, 0)
if not hit then return 'no such button' end
local r, d = hit:Get('AbsRect'), m:GetDisplayIndex() local x, y = math.floor(r.x + r.w / 2), math.floor(r.y + r.h / 2)
Mouse(d, 'move', x, y) Mouse(d, 'press', 'Left') Mouse(d, 'release', 'Left') return {x, y}"""
SHOW = "return tostring((Root().MANetSocket:Get('ShowFile')))"
STATE = ("return {show = tostring((Root().MANetSocket:Get('ShowFile'))), destination = CmdObj().Destination:ToAddr(), "
         "patch_closed = Patch():Addr() == ShowData().LivePatch:Addr(), environment = tostring(CurrentEnvironment().name), "
         "selected = SelectionCount(), line = CmdObj().cmdtext, question = GetTopModal() and GetTopModal().name or 'none'}")


def answer(buttons, secs=12):
    """Presses the first of `buttons` on each question until none is open."""
    end, quiet = time.time() + secs, 0
    while time.time() < end and quiet < 2:
        try:
            t = lua(TEXTS, 6)
        except Hung:
            print("   (Lua is not answering yet)")
            continue
        if t == "none":
            quiet += 1
            time.sleep(0.5)
            continue
        quiet = 0
        print("   question:", json.dumps(t))
        for b in buttons:
            if any(x.lower() == "button: " + b.lower() for x in t):
                name = next(x[8:] for x in t if x.lower() == "button: " + b.lower())
                print("   press", name, "->", lua(PRESS % name.replace("'", "\\'")))
                break
        time.sleep(1.2)


def save_base():
    answer(["Cancel", "Ok", "OK"])
    lua("return CmdIndirect('SaveShow \"Rig base\"')")
    time.sleep(1.5)
    answer(["OK", "Ok", "Yes"])
    print("base show:", lua(SHOW))


def fresh():
    print("-- a clean show")
    answer(["Cancel", "Ok", "OK"])
    lua("Cmd('ClearAll') return CmdIndirect('LoadShow \"Rig base\"')")
    time.sleep(4)
    answer(["Don't Save", "Don't save", "No", "Load", "OK", "Ok", "Yes"], 25)
    td = connect()
    print("  ", json.dumps(lua(STATE)), "link:", td.send("hi"))
    return td


# Counts the passes of our own tick, on the console.
TICKS = """local D = ... local g = D.so.gettime
if not RIGT then RIGT = {} end
RIGT.n, RIGT.max, RIGT.last, RIGT.t0 = 0, 0, g(), g()
if D.beat ~= RIGT.mine then local b = D.beat RIGT.mine = function(now) local T = RIGT T.n = T.n + 1 T.max = math.max(T.max, now - T.last) T.last = now return b(now) end D.beat = RIGT.mine end return 'counting'"""
TICKED = "local T = RIGT return {passes = T.n, per_second = T.n / math.max(T.last - T.t0, 0.001), longest_gap = T.max}"
