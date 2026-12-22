# timeout 300
"""What GetTopModal() gives with ordinary menus and windows open, and whether our keys are refused."""
import json
import re
import time

import win
from fresh import fresh, answer, TEXTS
from rigctl import lua, shot

td = fresh()
M = "local m = GetTopModal() if not m then return 'nothing' end local p = m:Parent() return {class = m:GetClass(), name = m.name, parent = p and {p:GetClass(), p.name}, display = m:GetDisplayIndex()}"


def look(label):
    time.sleep(1.5)
    m = lua(M)
    st = td.want("st", 0.7).get("st")
    print("##", label)
    print("   GetTopModal ->", json.dumps(m))
    if m != "nothing":
        t = lua(TEXTS)
        print("   texts ->", json.dumps(t[:14] if isinstance(t, list) else t))
    print("   ask ->", json.dumps((json.loads(st) if st else {}).get("ask")))
    print("   key NUM1 ->", td.send("key", "NUM1"), "line", json.dumps(lua("return CmdObj().cmdtext")))
    shot("modal-" + re.sub(r"\W+", "-", label)[:30])


def esc(n=2):
    for _ in range(n):
        lua("Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 1")
        time.sleep(0.6)


def word(rx, x0=0, y0=0):
    at = [(t, x, y) for t, x, y in win.ocr(win.grab()) if x >= x0 and y >= y0 and re.search(rx, t.strip(), re.I)]
    print("   press", rx, "->", at[:3])
    if at:
        win.click(at[0][1], at[0][2])
        time.sleep(1.5)
    return bool(at)


look("nothing open")
esc()
print("prepare", td.js("return {Cmd('Fixture 1 Thru 5'), Cmd('Store Group 1 /NoConfirmation'), Cmd('At 50'), Cmd('Store Sequence 31 /NoConfirmation'), Cmd('Store Preset 1.1 /NoConfirmation')}"))
win.click(300, 250)
look("Add Window")
esc()
win.click(25, 136)
look("Menu (gear)")
if word("^Patch$"):
    time.sleep(3)
    look("Patch window")
    esc()
    print("   patch closed ->", lua("return {Patch():Addr() == ShowData().LivePatch:Addr(), CmdObj().Destination:ToAddr()}"))
    answer(["No", "Cancel", "Ok", "OK"], 5)
    lua("return Cmd('ChangeDestination Root')")
    shot("modal-after-patch")
esc()
td.send("cmd", "Fixture 1 Thru 5")
time.sleep(0.4)
win.click(300, 1010)
look("encoder pressed (calculator)")
esc()
for c in ("Edit Sequence 31", "Edit Preset 1.1", "Label Group 1", "Delete Group 1"):
    td.send("cmd", c)
    look(c)
    esc()
    answer(["Cancel", "No", "Ok", "OK"], 3)
for x, name in ((25, "the button under the gear"),):
    win.click(x, 215)
    look(name)
    esc()
answer(["Cancel", "No", "Ok", "OK"], 4)
esc()
print("end ->", json.dumps(lua(M)), td.send("hi"))
shot("modal-end")
