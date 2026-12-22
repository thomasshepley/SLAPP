# timeout 300
"""Presses that open a question: which ways keep our link going, and who can answer it."""
import json
import re
import subprocess
import time

from PIL import Image

import win
from fresh import fresh, answer, TEXTS, PRESS, TICKS, TICKED
from rigctl import lua, shot

td = fresh()
LINE = "return {line = CmdObj().cmdtext, last = CmdObj().lastcommand, selected = SelectionCount()}"
G = "local g = ObjectList('Group %d')[1] return g and {g.name, #(g.SELECTIONDATA or {})} or 'none'"


def say(label, x):
    print(label, "->", x if isinstance(x, str) else json.dumps(x), flush=True)


say("prepare", td.js("return {Cmd('Fixture 111 Thru 113'), Cmd('Store Group 1 \"Auras\" /NoConfirmation'), Cmd('ClearAll'), "
                     "Cmd('Fixture 111 Thru 113 At 100'), Cmd('Store Sequence 31 \"Flash me\" /NoConfirmation'), Cmd('ClearAll'), Cmd('Assign Sequence 31 At Page 1.205')}"))
say("a Quickey of the rig's own", td.js("Cmd('Store Quickey 900 /NoConfirmation') local q = ObjectList('Quickey 900')[1] return q and {q.name, tostring(q:Set('Code', 'PLEASE')), (q:Get('Code', 1))} or 'none'"))


def open_it(label, last):
    """STORE GROUP 1 on the shipped keys, then the last press the way under test."""
    print("==", label)
    td.send("key", "ESC"), td.send("cmd", "ClearAll"), td.send("cmd", "Fixture 1 Thru 5")
    time.sleep(0.4)
    for k in ("STORE", "GROUP", "NUM1"):
        td.send("key", k)
    time.sleep(0.2)
    say("line", td.js(LINE))
    td.run("ObjectList('Quickey 900')[1]:Set('Code', 'PLEASE')")
    td.run(TICKS)
    say("last press", td.run(last, 5))
    time.sleep(2)
    say("question", lua(TEXTS))
    say("hi meanwhile", td.send("hi", timeout=3))
    say("our tick meanwhile", lua(TICKED))
    say("line", lua(LINE))


def cancel():
    say("Cancel", lua(PRESS % "Cancel"))
    time.sleep(0.8)
    say("hi", td.send("hi", timeout=5)), say("question", lua(TEXTS)), say("Group 1", lua(G % 1))


TIMER = "Timer(function() Cmd('Press Quickey 900') end, 0, 1)"
INDIRECT = "CmdIndirect('Press Quickey 900')"
CHANGE = " ObjectList('Quickey 900')[1]:Set('Code', 'NUM5')"
open_it("a. PLEASE from its own Timer", TIMER)
print("-- the other things the app sends, while the question is open: answer and seconds")
for op, b in (("press", "1.205"), ("unpress", "1.205"), ("fader", "1.205 50"), ("bank", "2"), ("ma", "1"), ("ma", "0"), ("cmd", "Go+ Sequence 31"), ("cmd", "Off Sequence 31"),
              ("turn", "Dimmer 5"), ("tap", "Group 1|Group 1"), ("key", "NUM5")):
    a = time.time()
    r = td.send(op, b, timeout=4)
    say(f"{op} {b}", [r, round(time.time() - a, 2), "question " + ("closed" if lua(TEXTS) == "none" else "open")])
    if r is None:
        say("  hi", td.send("hi", timeout=3))
        break
    time.sleep(0.2)
say("line", lua(LINE))
cancel()
td.send("key", "ESC")
open_it("b. PLEASE by CmdIndirect", INDIRECT)
cancel()
open_it("a2. Timer, and the Quickey's Code changed to NUM5 straight afterwards", TIMER + CHANGE)
if lua(TEXTS) != "none":
    cancel()
open_it("b2. CmdIndirect, and the Quickey's Code changed to NUM5 straight afterwards", INDIRECT + CHANGE)
if lua(TEXTS) != "none":
    cancel()
print("== c. cmd \"Store Group 1\" (CmdIndirect already)")
td.send("key", "ESC"), td.send("cmd", "ClearAll"), td.send("cmd", "Fixture 1 Thru 5")
time.sleep(0.4)
td.run(TICKS)
say("cmd", td.send("cmd", "Store Group 1"))
time.sleep(2)
say("question", lua(TEXTS)), say("hi", td.send("hi", timeout=3)), say("our tick", lua(TICKED))
if lua(TEXTS) != "none":
    cancel()

print("== answered from the web remote")
print("web remote on:", lua("local w = Root().WebServer pcall(w.Set, w, 'Enabled', 'Yes') pcall(w.Set, w, 'WebRemote', 'Yes') return {tostring((w:Get('Enabled', 1))), tostring((w:Get('WebRemote', 1)))}"))
time.sleep(2)
p = subprocess.Popen(["node", "remote.js"], cwd="C:/rig/node", stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def web(line):
    p.stdin.write(line + "\n")
    p.stdin.flush()
    return p.stdout.readline().strip()


def words(name):
    web("shot " + name)
    return win.ocr(Image.open(f"C:/rig/out/web/{name}.png").convert("RGB"))


print("browser:", p.stdout.readline().strip())
print("before:", " | ".join(t for t, _, _ in words("q1-before"))[:500])
open_it("the question again (Timer)", TIMER)
w = words("q2-question")
print("in the browser:", " | ".join(t for t, _, _ in w)[:900])
at = [(x, y) for t, x, y in w if re.fullmatch(r"\W*Overwrite\W*", t.strip(), re.I)]
print("Overwrite there at:", at)
if at:
    say("click", web(f"click {at[0][0]:.0f} {at[0][1]:.0f}"))
    time.sleep(1.5)
    words("q3-clicked")
    say("question after the click", lua(TEXTS))
    say("Group 1 (5 when it was overwritten)", lua(G % 1))
shot("question-web")
if lua(TEXTS) != "none":
    print("answered on the console instead:", lua(PRESS % "Overwrite"))
    time.sleep(1)
    say("Group 1 (5 when it was overwritten)", lua(G % 1))
print("== afterwards")
say("hi", td.send("hi", timeout=5))
td.send("cmd", "ClearAll"), td.send("cmd", "Fixture 1 Thru 3")
time.sleep(0.4)
say("key STORE", td.send("key", "STORE")), say("tap Group 70 (new)", td.send("tap", "Group 70|Group 70"))
time.sleep(0.5)
say("Group 70", lua(G % 70)), say("line", lua(LINE))
td.send("cmd", "ClearAll")
time.sleep(0.3)
say("tap Group 1, nothing waiting", td.send("tap", "Group 1|Group 1"))
time.sleep(0.4)
say("selected", lua(LINE))
try:
    web("end")
except OSError:
    pass
p.kill()
answer(["Cancel", "Ok", "OK"])
