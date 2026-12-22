# timeout 260
"""Our own console code, checked in the order the app uses it. Raw answers."""
import json
import time

from rigctl import lua, out, shot
from td import TD, start, connect

td = connect()
LINE = "local o = CmdObj() return {line = o.cmdtext, last = o.lastcommand, selected = SelectionCount(), ma = tostring(Root().MASTATE)}"
PAGE = "return {showing = CurrentExecPage() and CurrentExecPage().No, name = CurrentExecPage() and CurrentExecPage().name}"
MODAL = "local m = GetTopModal() return m and {m:GetClass(), m.name} or 'none'"


def say(label, *a):
    print(label, *(json.dumps(x) if not isinstance(x, str) else x for x in a))


def js(label, code, wait=0.0):
    time.sleep(wait)
    say(label + " ->", td.js(code))


print("== 1. hi, core, hi")
say("socket ->", lua("return {TD.u:getsockname()}"))
say("hi ->", td.send("hi"))

print("== a sequence on 201, one with Flash on 205, a fixture selected")
js("prepare", """local r = {}
local function c(s) r[#r + 1] = {s, Cmd(s)} end
c('ClearAll') c('Fixture 1 Thru 5 At 100') c('Store Sequence 11 Cue 1 "Look one" /NoConfirmation') c('Fixture 1 Thru 5 At 30') c('Store Sequence 11 Cue 2 "Look two" /NoConfirmation')
c('Label Sequence 11 "Rig main"') c('ClearAll') c('Assign Sequence 11 At Page 1.201')
c('Fixture 111 Thru 113 At 100') c('Store Sequence 31 "Flash me" /NoConfirmation') c('ClearAll') c('Assign Sequence 31 At Page 1.205')
local e = ObjectList('Page 1.205')[1]
r[#r + 1] = {'205', e and e:GetClass(), e and pcall(e.Set, e, 'KeyPress', 'Flash'), e and pcall(e.Set, e, 'KeyUnpress', 'Flash'), e and tostring((e:Get('KeyPress', 1)))}
c('Select Sequence 11') c('Go+ Sequence 11') c('Fixture 111 Thru 113') c('Store Group 1 "Auras" /NoConfirmation')
return r""")

print("== 2. want: each part")
for b in ("1", "2", "4"):
    say(f"bank {b} ->", td.send("bank", b))
    got = td.want("st en ex cu ms" if b == "2" else "en", 2)
    for k, v in got.items():
        say(f"[{k}] {len(v)} bytes:", v[:3500])
        open(out(f"td/link-{k}-bank{b}.json"), "w", encoding="utf-8").write(v)

print("== 3. MA held")
js("page showing", PAGE)
say("ma 1 ->", td.send("ma", "1"))
js("at once", LINE)
js("page showing", PAGE, 0.3)
js("made", "local q, p = ObjectList('Quickey 9001')[1], ObjectList('Page 9001')[1] return {q and q.name, q and tostring((q:Get('Code', 1))), p and p.name, #ObjectList('Page 9001')}")
js("1 s later", LINE, 1)
say("key STORE ->", td.send("key", "STORE"))
js("MA + STORE", LINE, 0.4)
js("question", MODAL)
shot("link-ma-store")
say("ma 0 ->", td.send("ma", "0"))
js("let go", LINE, 0.3)
say("key ESC ->", td.send("key", "ESC"))
js("after ESC", LINE, 0.3)
js("question", MODAL)
say("key STORE without MA ->", td.send("key", "STORE"))
js("STORE", LINE, 0.4)
td.send("key", "ESC")
time.sleep(0.3)

PRESS = """
local hit
local function walk(h, d) if d > 9 then return end for _, c in ipairs(h:UIChildren() or {}) do if c:GetClass() == 'Button' and c.Text == '%s' then hit = c end walk(c, d + 1) end end
local m = GetTopModal() if not m then return 'no question' end walk(m, 0)
if not hit then return 'no such button' end
local r, d = hit:Get('AbsRect'), m:GetDisplayIndex() local x, y = math.floor(r.x + r.w / 2), math.floor(r.y + r.h / 2)
Mouse(d, 'move', x, y) Mouse(d, 'press', 'Left') Mouse(d, 'release', 'Left') return {x, y}"""
TITLE = "local m = GetTopModal() if not m then return 'none' end local t = {} local function walk(h, d) if d > 9 then return end for _, c in ipairs(h:UIChildren() or {}) do local ok, x = pcall(function() return c.Text end) if ok and x and x ~= '' then t[#t + 1] = tostring(x) end walk(c, d + 1) end end walk(m, 0) return t"
G = "local g = ObjectList('Group %d')[1] return g and {g.name, #(g.SELECTIONDATA or {})} or 'none'"


def store_on(label, n, tap):
    """STORE, then the tap; is a question open, does the link answer meanwhile, and after Cancel?"""
    print("--", label)
    td.send("cmd", "ClearAll"), td.send("cmd", "Fixture 1 Thru 3")
    time.sleep(0.3)
    say("key STORE ->", td.send("key", "STORE"))
    time.sleep(0.2)
    say("tap ->", tap(n))
    time.sleep(0.6)
    say("question (asked beside the link) ->", lua(TITLE))
    say("hi while it's open ->", td.send("hi", timeout=3))
    shot("link-" + label.split()[0] + f"-group{n}")
    if lua(MODAL) != "none":
        say("Cancel ->", lua(PRESS % "Cancel"))
        time.sleep(0.8)
        say("question ->", lua(MODAL))
        say("hi after Cancel ->", td.send("hi", timeout=5))
    say(f"Group {n} ->", lua(G % n))
    say("line ->", lua(LINE))
    if td.send("hi", timeout=2):
        td.send("key", "ESC")
    time.sleep(0.3)


print("== 4. key STORE, then a tap on a group")
say("Group 1 before ->", lua(G % 1))
store_on("shipped tap, a new group", 61, lambda n: td.send("tap", f"Group {n}|Group {n}"))
store_on("shipped tap, a group that exists", 1, lambda n: td.send("tap", f"Group {n}|Group {n}", timeout=4))
td = connect()
OWN = "local D = ... Timer(function() D.ops.tap({}, 'Group %d|Group %d') end, 0, 1) return 'later'"
store_on("own-timer tap, a group that exists", 1, lambda n: td.run(OWN % (n, n)))
store_on("own-timer tap, a new group", 62, lambda n: td.run(OWN % (n, n)))
LAST = """local D = ... D.ops.key({}, 'GROUP') D.ops.key({}, 'NUM%d')
local q for n = 9001, 9020 do local o = ObjectList('Quickey ' .. n)[1] if o and o.name == 'TitanDeck key' then q = n o:Set('Code', 'PLEASE') end end
CmdIndirect('Press Quickey ' .. q) return q"""
store_on("indirect PLEASE, a group that exists", 1, lambda n: td.run(LAST % n))
td = connect()
td.send("cmd", "ClearAll")
say("tap with nothing waiting ->", td.send("tap", "Group 61|Group 61"))
js("line", LINE, 0.3)

print("== 5. flash, fader, bank, turn")
ACT = "local s = ObjectList('Sequence 31')[1] return {active = s:HasActivePlayback(), fader = s:GetFader{token = 'FaderMaster'}, }"
js("before", ACT)
say("press ->", td.send("press", "1.205"))
js("held", ACT, 0.4), js("1 s later", ACT, 1)
say("unpress ->", td.send("unpress", "1.205"))
js("let go", ACT, 0.4)
say("fader 1.205 42.5 ->", td.send("fader", "1.205 42.5"))
js("then", ACT, 0.3)
td.send("cmd", "ClearAll"), td.send("cmd", "Fixture 111 Thru 113")
time.sleep(0.4)
VAL = "local t = {} for _, a in ipairs{'Dimmer', 'Pan', 'Tilt'} do local u = GetUIChannelIndex(SelectionFirst(), GetAttributeIndex(a)) local p = u and GetProgPhaser(u, false) t[a] = p and p[1] and p[1].absolute or 'none' end return t"
for b, turns in (("1", ["Dimmer 10", "Dimmer 5", "Dimmer -3 fine"]), ("2", ["Pan 10", "Pan -4", "Pan 1 fine", "Tilt 20"])):
    say(f"bank {b} ->", td.send("bank", b))
    td.want("en", 1)
    for t in turns:
        say(f"turn {t} ->", td.send("turn", t))
        js("values", VAL, 0.15)
shot("link-encoders")
td.send("cmd", "ClearAll")

print("== 6. the app goes quiet with a flash and MA held")
say("press ->", td.send("press", "1.205")), say("ma 1 ->", td.send("ma", "1"))
say("held ->", lua("return {active = ObjectList('Sequence 31')[1]:HasActivePlayback(), ma = tostring(Root().MASTATE), live = TD.live}"))
for s in (8, 4, 3):
    time.sleep(s)
    say(f"+{s} s quiet ->", lua("return {active = ObjectList('Sequence 31')[1]:HasActivePlayback(), ma = tostring(Root().MASTATE), live = TD.live}"))
say("port 8800 free again ->", lua("local u = require('socket').udp4() local a, b = u:setsockname('*', 8800) u:close() return {tostring(a), tostring(b)}"))
start(8800, "rig1")
time.sleep(1)
td = TD("rig1", 8800)
say("hi after starting again ->", td.send("hi"))
