# timeout 200
"""The question about saving the show, and keys with the encoder's calculator or a text box open."""
import json
import re
import time

import win
from fresh import fresh, answer, TEXTS
from rigctl import lua, shot

td = fresh()
FIELDS = """local out = {}
local function walk(h, d) for _, c in ipairs(h:UIChildren() or {}) do local k = c:GetClass() if k:find('Edit') or k:find('Input') then local r = {k, c.name} for _, p in ipairs{'Text', 'Content', 'Value'} do local ok, v = pcall(function() return c[p] end) if ok and v ~= nil then r[#r + 1] = p .. '=' .. tostring(v) end end out[#out + 1] = r end if d > 0 then walk(c, d - 1) end end end
local m = GetTopModal() if not m then return 'nothing open' end walk(m, 9) return out"""
DIM = "local t = GetProgPhaser and GetUIChannelIndex(ObjectList('Fixture 1')[1]:Get('SubfixtureIndex') or 0, GetAttributeIndex('Dimmer')) local p = t and GetProgPhaser(t, false) return p and p[1] and p[1].absolute or 'none'"


def st():
    s = td.want("st", 0.9).get("st")
    j = json.loads(s) if s else {}
    return json.dumps({k: j.get(k) for k in ("ask", "answers", "line")}, ensure_ascii=False)


def key(k):
    a = time.time()
    r = td.send("key", k, timeout=4)
    print(f"   key {k} ->", r, f"{(time.time() - a) * 1000:.0f} ms | hi", td.send("hi", timeout=3))
    time.sleep(0.5)
    m = lua("local m = GetTopModal() return m and {m:GetClass(), m.name} or 'nothing open'")
    print("      open:", json.dumps(m), "| command line:", json.dumps(lua("return CmdObj().cmdtext")), "| Dimmer of fixture 1:", json.dumps(lua(DIM)))
    if m != "nothing open":
        print("      its fields:", json.dumps(lua(FIELDS)))
    print("      stuck:", lua("return tostring(TD.stuck)"), "queued:", lua("return #TD.queue"))


print("prepare", td.js("return {Cmd('Fixture 1 Thru 5'), Cmd('Store Group 1 /NoConfirmation'), Cmd('At 50')}"))
print("== the calculator an encoder opens")
win.click(300, 1010)
time.sleep(1.5)
print("open:", json.dumps(lua(TEXTS))[:300])
print("st ->", st())
print("its fields:", json.dumps(lua(FIELDS)))
shot("calc-open")
key("NUM5")
shot("calc-num5")
key("ESC")
shot("calc-esc")
if lua(TEXTS) != "none":
    print("   still open; a second ESC")
    key("ESC")
lua("Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 1")
time.sleep(0.8)
key("NUM5")
key("ESC")
print("== the calculator again: NUM5 then PLEASE")
win.click(300, 1010)
time.sleep(1.5)
key("NUM5")
key("PLEASE")
shot("calc-please")
lua("Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 1")
time.sleep(0.8)
td.send("key", "ESC")
print("== Add Window open")
win.click(300, 250)
time.sleep(1.5)
print("open:", json.dumps(lua("local m = GetTopModal() return m and {m:GetClass(), m.name} or 'nothing open'")), "st ->", st())
key("NUM5")
key("ESC")
lua("Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 1")
time.sleep(0.8)
td.send("key", "ESC")
print("== Label Group 1: a box to type in")
td.send("cmd", "Label Group 1")
time.sleep(1.5)
print("st ->", st())
key("NUM5")
shot("label-box")
lua("Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 1")
time.sleep(1)
answer(["Cancel"], 3)
print("== LoadShow with unsaved changes: one look, no answer over the link")
td.send("cmd", "Label Group 1 \"Changed\"")
time.sleep(0.5)
print("cmd ->", td.send("cmd", 'LoadShow "Rig base"'))
time.sleep(1.5)
print("st ->", st())
print("raw texts:", json.dumps(lua(TEXTS)))
shot("save-question")
print("hi ->", td.send("hi"))
answer(["Cancel"], 6)
print("afterwards: st ->", st(), "hi ->", td.send("hi"), "show:", lua("return tostring((Root().MANetSocket:Get('ShowFile')))"))
