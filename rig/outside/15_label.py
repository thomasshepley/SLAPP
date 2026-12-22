# timeout 240
"""Keys with the console's name box open (Label Group 1), and a real question once more."""
import json
import time

from fresh import fresh, answer, TEXTS, TICKS, TICKED
from rigctl import lua, shot

td = fresh()
BOX = """local m = GetTopModal() if not m then return 'nothing open' end
local out = {class = m:GetClass(), name = m.name}
local function walk(h, d) for _, c in ipairs(h:UIChildren() or {}) do if c.name == 'InputField' or c.name == 'NoteField' then out[c.name] = tostring(c.Content) end if d > 0 then walk(c, d - 1) end end end
walk(m, 9) return out"""
STATE = "local g = ObjectList('Group 1')[1] return {group = g and g.name, size = g and #(g.SELECTIONDATA or {}), line = CmdObj().cmdtext, stuck = tostring(TD.stuck), queued = #TD.queue, selected = SelectionCount()}"


def show(what="now"):
    print(f"   {what}: box {json.dumps(lua(BOX))} | {json.dumps(lua(STATE))}", flush=True)


def send(op, b="", wait=0.6):
    a = time.time()
    r = td.send(op, b, timeout=5)
    print(f"{op} {b!r} -> {json.dumps(r)} after {(time.time() - a) * 1000:.0f} ms | hi {json.dumps(td.send('hi', timeout=3))}", flush=True)
    time.sleep(wait)
    show()
    return r


def st():
    s = td.want("st", 0.9).get("st")
    j = json.loads(s) if s else {}
    print("   st:", json.dumps({k: j.get(k) for k in ("ask", "answers", "line", "last")}) if s else "NOTHING SENT", flush=True)
    return j


def open_box():
    td.run(TICKS)
    send("cmd", "Label Group 1", 1.5)
    st()
    print("   our tick:", json.dumps(lua(TICKED)))


def close_box():
    """Only when ESC over the link did not: which call from Lua closes it."""
    for label, code in (("Keyboard Escape", "Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 1"),
                        ("CmdIndirect Press Quickey ESC", "local q = ObjectList('Quickey 9001')[1] q:Set('Code', 'ESC') return CmdIndirect('Press Quickey 9001')"),
                        ("Close on the box", "local m = GetTopModal() return {pcall(function() return m:Close() end)}")):
        if lua(BOX) == "nothing open":
            return
        print("   STILL OPEN. trying", label, "->", json.dumps(lua(code)))
        time.sleep(1)
        show("after " + label)


print("prepare ->", td.js("return {Cmd('Fixture 111 Thru 113'), Cmd('Store Group 1 \"Auras\" /NoConfirmation'), Cmd('ClearAll')}"))
show("before")
print("===== 1 and 2: the box, then NUM5")
open_box()
shot("label-open")
send("key", "NUM5")
shot("label-num5")
print("===== 3: ESC")
send("key", "ESC")
st()
close_box()
send("key", "ESC")
print("===== 3 again: NUM5 and PLEASE")
open_box()
send("key", "NUM5")
send("key", "PLEASE", 1)
st()
shot("label-please")
close_box()
print("===== keys afterwards")
send("key", "NUM5")
send("key", "ESC")
print("===== 5: a real question")
print("name and selection back ->", td.js("return {Cmd('Label Group 1 \"Auras\"'), Cmd('ClearAll'), Cmd('Fixture 1 Thru 5')}"))
send("key", "STORE")
td.run(TICKS)
send("tap", "Group 1|Group 1")
j = st()
print("   our tick:", json.dumps(lua(TICKED)))
r = send("key", "CLEAR")
print("EXACT REFUSAL:", r[1] if r else None)
send("answer", str(j.get("ask")) + "\nCancel", 1)
st()
send("key", "STORE")
send("tap", "Group 75|Group 75")
print("Group 75 ->", json.dumps(lua("local g = ObjectList('Group 75')[1] return g and {g.name, #(g.SELECTIONDATA or {})} or 'none'")))
shot("label-end")
answer(["Cancel"], 3)
