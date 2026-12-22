# timeout 330
"""Our console code against a show with fixtures and executors: keys, Cmd/CmdIndirect, flash, encoders, MA, readers."""
import json
import time

import win
from rigctl import out, shot
from td import connect

td = connect()
S = "local o = CmdObj() return {line = o.cmdtext, last = o.lastcommand, selected = SelectionCount(), ma = tostring((Root():Get('MASTATE', 1)))}"


def st(label, wait=0.25):
    time.sleep(wait)
    print("   ", label, json.dumps(td.js(S)))


def do(op, body="", wait=0.25):
    r = td.send(op, body)
    print(op, body, "->", r)
    st("then", wait)
    return r


print("== store a group with keys (from the Timer)")
do("cmd", "ClearAll")
do("cmd", "Fixture 101 Thru 103")
do("key", "STORE")
for k in ("GROUP", "NUM5", "PLEASE"):
    do("key", k)
shot("td-store-group-keys")
print("Group 5:", td.js("local g = ObjectList('Group 5')[1] return g and {g.name, g:ToAddr()} or 'none'"), "modal", td.js("local m = GetTopModal() return m and m:GetClass() or 'none'"))
do("key", "ESC")
print("== key STORE, then the pool item as a command, the way a tap on our own pool would send it")
for via in ("CmdIndirect", "Cmd"):
    n = 6 if via == "CmdIndirect" else 7
    do("cmd", "Fixture 101 Thru 103")
    do("key", "STORE")
    print(via, "->", td.js(f"return {via}('Group {n}')"))
    st("then")
    print(f"Group {n}:", td.js(f"local g = ObjectList('Group {n}')[1] return g and g.name or 'none'"))
    do("key", "ESC")
    do("key", "CLEAR")
print("== the same with the line text: cmdtext .. 'Group n' run as one command")
do("cmd", "Fixture 101 Thru 103")
do("key", "STORE")
print(td.js("local t = CmdObj().cmdtext .. 'Group 8' return {t, Cmd(t)}"))
st("then")
print("Group 8:", td.js("local g = ObjectList('Group 8')[1] return g and g.name or 'none'"))
do("key", "ESC")
do("key", "OOPS")
print("== tap: finishes a waiting Store? with keyboard shortcuts as found, then toggled")
SC = "local p = CurrentProfile() local r = {} for i = 0, p:PropertyCount() - 1 do local n = p:PropertyName(i) if n:find('SHORT') then r[n] = tostring((p:Get(n, 1))) end end return r"
for n, mode in ((41, "as found"), (42, "after F10"), (43, "after F10 again")):
    print("shortcuts", mode, td.js(SC))
    do("cmd", "Fixture 101 Thru 103")
    do("tap", f"Group {n}|Group {n}")
    do("key", "STORE")
    do("tap", f"Group {n}|Group {n}", 0.5)
    print(f"Group {n}:", td.js(f"local g = ObjectList('Group {n}')[1] return g and g.name or 'none'"), "modal", td.js("local m = GetTopModal() return m and m:GetClass() or 'none'"))
    do("cmd", "ClearAll")
    print("tap with nothing waiting selects it:")
    do("tap", f"Group {n}|Group {n}")
    do("key", "FIXTURE"), do("key", "NUM1"), do("key", "THRU"), do("key", "NUM3"), do("key", "PLEASE")
    do("cmd", "ClearAll")
    do("tap", f"Preset 4.{n}|Preset 4.{n}")
    win.key("F10")
    time.sleep(0.5)
print("line now empty?")
st("then")
td.send("cmd", "ClearAll")

print("== Cmd and CmdIndirect from the Timer")
print(td.js("""local g = D.so.gettime local r = {}
local function t(n, f) local a = g() local v = f() r[#r + 1] = {n, tostring(v), math.floor((g() - a) * 1e5) / 100, CmdObj().lastcommand} end
t('Cmd good', function() return Cmd('Fixture 1') end)
t('selected in the same call', SelectionCount)
t('Cmd unknown word', function() return Cmd('Blorp 5') end)
t('Cmd missing object', function() return Cmd('Go+ Sequence 1999') end)
t('CmdIndirect', function() return CmdIndirect('Fixture 1 Thru 3') end)
t('selected in the same call', SelectionCount)
t('CmdIndirectWait', function() return CmdIndirectWait and 'exists' end)
RIGs = nil Timer(function() RIGs = SelectionCount() end, 0.05, 1)
return r"""))
time.sleep(0.4)
print("selected 50 ms after CmdIndirect:", td.js("return RIGs"))
td.send("cmd", "ClearAll")

print("== executors: flash, fader")
print(td.js("""return {Cmd('Fixture 101 Thru 103 At 100'), Cmd('Store Sequence 31 "Flash me" /NoConfirmation'), Cmd('ClearAll'),
  Cmd('Assign Sequence 31 At Page 1.205'), Cmd('Set Page 1.205 Property "KeyPress" "Flash"'),
  Cmd('Set Page 1.205 Property "KeyUnpress" "Flash"')}"""))
ACT = "local s = ObjectList('Sequence 31')[1] local e = ObjectList('Page 1.205')[1] return {active = s:HasActivePlayback(), key = e:Get('KeyPress', 1), un = e:Get('KeyUnpress', 1), fader = s:GetFader{token = 'FaderMaster'}, dmx = GetDMXValue and GetDMXValue(1, 2)}"
print("before", td.js(ACT))
print("press", td.send("press", "1.205"))
time.sleep(0.3)
print("held", td.js(ACT))
time.sleep(1)
print("still held", td.js(ACT))
print("unpress", td.send("unpress", "1.205"))
time.sleep(0.3)
print("after", td.js(ACT))
print("fader", td.send("fader", "1.205 42.5"))
time.sleep(0.2)
print(td.js(ACT))

print("== encoders: Dimmer and Pan")
td.send("cmd", "Fixture 101 Thru 103")
time.sleep(0.3)
VAL = "local t = {} for _, a in ipairs{'Dimmer', 'Pan', 'Tilt'} do local u = GetUIChannelIndex(SelectionFirst(), GetAttributeIndex(a)) local p = u and GetProgPhaser(u, false) t[a] = p and p[1] and p[1].absolute or 'none' end return t"
for b, turns in (("1", ["Dimmer 10", "Dimmer 5", "Dimmer -3 fine"]), ("2", ["Pan 10", "Pan -4", "Pan 1 fine", "Tilt 20"])):
    print("bank", b, td.send("bank", b))
    en = td.want("en", 1.2).get("en")
    print("en:", en)
    open(out(f"td/en-bank{b}.json"), "w").write(en or "")
    for t in turns:
        print("turn", t, td.send("turn", t), td.js(VAL))
shot("td-encoders")

print("== MA key")
print("ma 1", td.send("ma", "1"))
st("held", 0.2)
do("key", "STORE")
print("ma 0", td.send("ma", "0"))
st("released", 0.2)
do("key", "ESC")
do("key", "OOPS")

print("== select a sequence, start it, read everything")
print(td.js("return {Cmd('Select Sequence 11'), Cmd('Go+ Sequence 11'), Cmd('Select EncoderBank 4')}"))
got = td.want("st en ex cu ms jb", 4)
for k, v in got.items():
    print(k, v[:3000])
    open(out(f"td/show-{k}.json"), "w", encoding="utf-8").write(v)
for p in ("Group", "Sequence", "Preset 4", "Preset 21", "Macro", "View", "Page", "Layout", "World", "Filter", "MAtricks", "Plugin", "Timecode", "Quickey"):
    r = td.send("pool", p)
    print("pool", p, "->", r and (r[0], r[1][:400]))
print("reader cost, ms a call:", td.js("""
local g = D.so.gettime local r = {}
for _, k in ipairs{'st', 'en', 'ex', 'cu', 'ms'} do
  local c = D.c.rig1 local keep = c.want c.want = {[k] = true}
  local a, n = g(), 20
  for i = 1, n do D.beat(a + i * 100) end
  r[k] = math.floor((g() - a) / n * 1e5) / 100
  c.want = keep
end
return r"""))
print(td.js("return {Cmd('Off Sequence 11'), Cmd('ClearAll')}"))
shot("td-end")
