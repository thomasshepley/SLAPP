# timeout 400
"""The shipped keys and taps when the console asks something, answered from the web remote."""
import json
import re
import subprocess
import time

from PIL import Image

import win
from fresh import fresh, answer, TEXTS, PRESS, TICKS, TICKED
from rigctl import lua, shot
from td import TD, connect, start

td = fresh()
LINE = "return {line = CmdObj().cmdtext, last = CmdObj().lastcommand, selected = SelectionCount(), flash = ObjectList('Sequence 31')[1]:HasActivePlayback(), fader = ObjectList('Sequence 31')[1]:GetFader{token = 'FaderMaster'}, ma = tostring(Root().MASTATE), stuck = tostring(TD.stuck), queued = #TD.queue}"
G = "local g = ObjectList('Group %d')[1] return g and {g.name, #(g.SELECTIONDATA or {})} or 'none'"


def say(label, x):
    print(label, "->", x if isinstance(x, str) else json.dumps(x), flush=True)


def send(op, b="", timeout=5):
    a = time.time()
    r = td.send(op, b, timeout=timeout)
    say(f"{op} {b}", [r, f"{(time.time() - a) * 1000:.0f} ms"])
    return r


def ask():
    st = td.want("st", 0.8).get("st")
    j = json.loads(st) if st else {}
    return {k: j.get(k) for k in ("ask", "line", "last", "selected")} if j else st


say("prepare", td.js("return {Cmd('Fixture 111 Thru 113 At 100'), Cmd('Store Sequence 31 \"Flash me\" /NoConfirmation'), Cmd('ClearAll'), Cmd('Assign Sequence 31 At Page 1.205')}"))
say("Flash on 205", td.js("local e = ObjectList('Page 1.205')[1] e:Set('KeyPress', 'Flash') e:Set('KeyUnpress', 'Flash') return tostring((e:Get('KeyPress', 1)))"))
say("web remote on", lua("local w = Root().WebServer pcall(w.Set, w, 'Enabled', 'Yes') pcall(w.Set, w, 'WebRemote', 'Yes') return {tostring((w:Get('Enabled', 1))), tostring((w:Get('WebRemote', 1)))}"))
time.sleep(2)
p = subprocess.Popen(["node", "remote.js"], cwd="C:/rig/node", stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)


def web(line):
    p.stdin.write(line + "\n")
    p.stdin.flush()
    return p.stdout.readline().strip()


def words(name):
    td.send("hi", timeout=2)  # the link closes itself when nothing is heard for a while
    web("shot " + name)
    td.send("hi", timeout=2)
    w = win.ocr(Image.open(f"C:/rig/out/web/{name}.png").convert("RGB"))
    td.send("hi", timeout=2)
    return w


print("browser:", p.stdout.readline().strip())
td = connect()  # the browser took longer to start than the link waits
for button in ("Overwrite", "Cancel"):
    print("=====", button)
    # Group 1 holds the three Auras; five Dims are selected for the store.
    say("Group 1 again", td.js("Cmd('ClearAll') Cmd('Fixture 111 Thru 113') local r = Cmd('Store Group 1 \"Auras\" /Overwrite /NoConfirmation') Cmd('ClearAll') Cmd('Fixture 1 Thru 5') return {r, SelectionCount()}"))
    say("Group 1 before", lua(G % 1))
    send("press", "1.205")
    say("Flash held", lua(LINE))
    td.run(TICKS)
    send("key", "STORE")
    send("tap", "Group 1|Group 1")
    say("ask", ask())
    say("question", lua(TEXTS))
    time.sleep(2)
    say("our tick meanwhile", lua(TICKED))
    send("unpress", "1.205")
    time.sleep(0.4)
    say("0.4 s after unpress", lua(LINE))
    send("key", "CLEAR"), send("tap", "Group 1|Group 1"), send("ma", "1")
    send("fader", "1.205 60"), send("cmd", "Label Sequence 31 \"While asking\"")
    time.sleep(0.4)
    say("0.4 s after fader and cmd", lua(LINE))
    say("name of Sequence 31", lua("return ObjectList('Sequence 31')[1].name"))
    w = words("ask-" + button)
    print("in the browser:", " | ".join(t for t, _, _ in w)[:700])
    at = [(x, y) for t, x, y in w if re.fullmatch(r"\W*" + button + r"\W*", t.strip(), re.I)]
    if at:
        say(f"click {button} in the browser at {at[0]}", web(f"click {at[0][0]:.0f} {at[0][1]:.0f}"))
    time.sleep(1)
    if lua(TEXTS) != "none":
        words("ask-still-" + button)
        say("STILL OPEN; pressed on the console instead", lua(PRESS % button))
        time.sleep(1)
    say("question", lua(TEXTS)), say("ask", ask())
    say("Group 1 after (5 = overwritten, 3 = as it was)", lua(G % 1))
    say("1 s after the answer", lua(LINE)), say("name of Sequence 31", lua("return ObjectList('Sequence 31')[1].name"))
    time.sleep(1.5)
    say("2.5 s after the answer", lua(LINE))
    send("hi")
    if (lua(LINE) or {}).get("line"):
        send("key", "ESC")
    n = 71 if button == "Overwrite" else 72
    send("key", "STORE"), send("tap", f"Group {n}|Group {n}")
    time.sleep(0.4)
    say(f"Group {n}, new", lua(G % n)), say("line", lua(LINE))
    send("key", "CLEAR"), send("key", "CLEAR"), send("key", "CLEAR")
    time.sleep(0.3)
    say("after CLEAR three times", lua(LINE))
    send("ma", "1"), send("ma", "0")
shot("ask-end")
try:
    web("end")
except OSError:
    pass
p.kill()

print("===== time from key to its reply, 50 times each, ms")
for op, b in (("hi", ""), ("key", "NUM1"), ("bank", "1"), ("tap", "Group 1|Group 1")):
    if op == "tap":
        td.send("key", "ESC"), td.send("cmd", "ClearAll")
        time.sleep(0.4)
    t, lost = [], 0
    for _ in range(50):
        a = time.perf_counter()
        if td.send(op, b, timeout=3):
            t.append((time.perf_counter() - a) * 1000)
        else:
            lost += 1
    t.sort()
    if t:
        print(f"{op} {b}: least {t[0]:.0f}, median {t[len(t) // 2]:.0f}, 90% under {t[int(len(t) * .9)]:.0f}, most {t[-1]:.0f}, unanswered {lost}")
    if op == "key":
        say("line", str((lua(LINE) or {}).get("line"))), print("digits on it:", len(str((lua(LINE) or {}).get("line")).strip()))
td.send("key", "ESC"), td.send("cmd", "ClearAll")
time.sleep(0.5)
for asking in (False, True):
    print("===== the app goes quiet with a flash held, " + ("a question open" if asking else "and MA held, no question"))
    say("press", td.send("press", "1.205"))
    if asking:
        td.send("cmd", "Fixture 1 Thru 5")
        time.sleep(0.3)
        send("key", "STORE"), send("tap", "Group 1|Group 1")
    else:
        send("ma", "1")
    say("held", lua(LINE))
    time.sleep(14)
    say("after 14 s of quiet", lua(LINE)), say("question", lua(TEXTS)), say("link still running", lua("return tostring(TD.live)"))
    answer(["Cancel"], 4)
    say("after Cancel", lua(LINE))
    time.sleep(2)
    td = connect()
    say("hi after connecting again", td.send("hi"))
answer(["Cancel", "Ok", "OK"], 4)
