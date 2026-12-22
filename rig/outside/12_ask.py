# timeout 300
"""The shipped keys and taps when the console asks something, answered over the link."""
import json
import time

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
    return {k: j.get(k) for k in ("ask", "answers", "line", "selected")} if j else st


say("prepare", td.js("return {Cmd('Fixture 111 Thru 113 At 100'), Cmd('Store Sequence 31 \"Flash me\" /NoConfirmation'), Cmd('ClearAll'), Cmd('Assign Sequence 31 At Page 1.205')}"))
say("Flash on 205", td.js("local e = ObjectList('Page 1.205')[1] e:Set('KeyPress', 'Flash') e:Set('KeyUnpress', 'Flash') return tostring((e:Get('KeyPress', 1)))"))
for button in ("Merge", "Cancel"):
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
    say("what it is", lua("local m = GetTopModal() local p = m:Parent() return {m:GetClass(), m.name, p and p:GetClass(), p and p.name}"))
    q = ask()["ask"]
    print("-- answers that must be refused; the question has to stay open")
    send("answer", "Store to Group 9 'Other': Please choose store mode.\n" + button)
    send("answer", q + "\nLoad Defaults")
    say("question", "open" if lua(TEXTS) != "none" else "CLOSED"), say("Group 1", lua(G % 1))
    print("-- the real one")
    send("answer", q + "\n" + button)
    time.sleep(1)
    print("-- the same again, now it's gone")
    send("answer", q + "\n" + button)
    say("question", lua(TEXTS)), say("ask", ask())
    say("Group 1 after (8 = merged, 3 = as it was)", lua(G % 1))
    say("1 s after the answer", lua(LINE)), say("name of Sequence 31", lua("return ObjectList('Sequence 31')[1].name"))
    time.sleep(1.5)
    say("2.5 s after the answer", lua(LINE))
    send("hi")
    if (lua(LINE) or {}).get("line"):
        send("key", "ESC")
    n = 71 if button == "Merge" else 72
    send("key", "STORE"), send("tap", f"Group {n}|Group {n}")
    time.sleep(0.4)
    say(f"Group {n}, new", lua(G % n)), say("line", lua(LINE))
    send("key", "CLEAR"), send("key", "CLEAR"), send("key", "CLEAR")
    time.sleep(0.3)
    say("after CLEAR three times", lua(LINE))
    send("ma", "1"), send("ma", "0")
shot("ask-end")
shot("ask-end")
answer(["Cancel", "Ok", "OK"], 4)
