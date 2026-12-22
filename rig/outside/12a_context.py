# timeout 200
"""Which way of waiting keeps the console's context for a long job. Writes the first that passes to state/way.txt."""
import json
import time

from rigctl import lua
from td import connect

LOG = "C:/rig/state/context.txt"


def grab():
    try:
        ls = open(LOG, encoding="utf-8").read().split("\n")
        open(LOG, "w").close()
    except OSError:
        return []
    return [l for l in ls if l]


td = connect()
print("stand-in ->", td.run(open("C:/rig/files/start_way.lua", encoding="utf-8").read()))
print("helpers ->", td.run("""
function RIGL(s) local f = io.open('%s', 'a') f:write(s .. '\\n') f:close() end
function RIGC(tag)
  RIGL(tag .. ': CmdObj=' .. tostring(CmdObj() ~= nil) .. ' DataPool=' .. tostring(DataPool() ~= nil) .. ' ObjectList=' .. tostring((ObjectList('Fixture 1') or {})[1] ~= nil)
    .. ' Cmd=' .. tostring((Cmd('Fixture 1'))) .. ' selected=' .. tostring(SelectionCount()))
end
local g = D and D.so.gettime or require('socket').gettime
local b = TD.beat
RIGT = {n = 0, max = 0, last = g(), t0 = g()}
TD.beat = function(now) local T = RIGT T.n = T.n + 1 T.max = math.max(T.max, now - T.last) T.last = now b(now) end
function RIGJOB(w)
  RIGL('yieldable=' .. tostring(coroutine.isyieldable()))
  RIGC('before any wait')
  coroutine.yield(0.4) RIGC('after 0.4 s')
  coroutine.yield(0) RIGC('after 0')
  for _ = 1, 20 do coroutine.yield(0.05) end RIGC('after 20 x 0.05 s')
  Cmd('ClearAll')
  local function cd(s) local r = Cmd('ChangeDestination ' .. s) coroutine.yield(0.4) return r end
  RIGL('cd ' .. table.concat({cd('Root'), cd('"ShowData"."Patch"'), cd('"Stages"."Stage 1"."Fixtures"')}, ' '))
  local ft for _, f in ipairs(Patch().FixtureTypes:Children()) do if f.name:lower() == 'dimmer' then ft = f end end
  RIGL('AddFixtures=' .. tostring(AddFixtures{mode = ft.DMXModes[1], amount = 1, fid = tostring(800 + w), name = 'Way ' .. w, patch = {'8.00' .. w}}))
  coroutine.yield(0.2)
  RIGL('commit ' .. cd('Root'))
  local f = ObjectList('Fixture ' .. (800 + w))[1]
  RIGL('read back=' .. tostring(f and f.name) .. ' ' .. tostring(f and f:Get('Patch', 1)))
  RIGL('END')
end
function RIGBAD() coroutine.yield(0.2) RIGL('about to fail') error('deliberate') end
return 'ok'""" % LOG))
passed = None
for way in (1,):
    print(f"\n== way {way}:", {1: "a Timer of its own", 2: "a Lua command from CmdIndirect", 3: "a temporary plugin"}[way])
    grab()
    print("start ->", td.run(f"RIGWAY = {way} local T = RIGT T.n, T.max, T.t0 = 0, 0, T.last RIGGO('RIGJOB({way})') return RIGIMP or ''"))
    ls, end, slow = [], time.time() + 12, 0
    while time.time() < end and "END" not in ls:
        a = time.time()
        td.send("hi", timeout=3)
        slow = max(slow, time.time() - a)
        time.sleep(0.1)
        ls += grab()
    for l in ls:
        print("  ", l)
    print("   tick meanwhile:", json.dumps(td.js("local T = RIGT return {per_second = T.n / (T.last - T.t0), longest_gap = T.max}")), "slowest hi", round(slow, 2))
    good = "END" in ls and sum("CmdObj=true" in l and "ObjectList=true" in l and "Cmd=OK" in l for l in ls) == 4 and any(l == "AddFixtures=true" for l in ls) and any(l.startswith("read back=Way") for l in ls)
    if not good:
        td.run("Cmd('ChangeDestination Root')")
    print("   a job that fails ->", td.run("RIGGO('RIGBAD()')"))
    time.sleep(1.5)
    print("  ", grab(), "link:", td.send("hi"), "question:", td.js("local m = GetTopModal() return m and m.name or 'none'"))
    print("   PASSED" if good else "   did not pass")
    if way == 3:
        print("   delete ->", td.js("return Cmd('Delete Plugin 9001 /NoConfirmation')"))
    if good and not passed:
        passed = way
        open("C:/rig/state/way.txt", "w").write(str(way))
print("\nfirst that passed:", passed)
td.send("cmd", "ClearAll")
print("== a job through the stand-in: finishing, failing, stopped, asked to stop")
td.run("RIGWAY = 1")
JOB = "local D = ... local asked D.start('rig', function(wait, note, log) %s end) %s return 'started'"
STATE = "local j = D.job return {running = j.co ~= nil, done = j.done, finished = tostring(j.finished), failed = tostring(j.failed), result = tostring(j.result), log = j.log}"
LOOP = "for i = 1, 40 do wait(0.1) note(i, 40, 'step') Cmd('Fixture 1') if asked then log('tidied up') return 'Stopped as asked.' end end return 'all done'"
for label, body, ask, stop in (("finishes", "wait(0.2) log(Cmd('Fixture 1 Thru 3')) wait(0.2) return 'selected ' .. SelectionCount()", "", False),
                               ("fails", "wait(0.2) error('on purpose')", "", False),
                               ("stop without ask", LOOP, "", True),
                               ("stop with ask", LOOP, "D.job.ask = function() asked = true end", True)):
    print(label, "->", td.run(JOB % (body, ask)))
    time.sleep(1)
    print("   ", json.dumps(td.js(STATE)))
    if stop:
        print("    stop ->", td.send("stop"))
        time.sleep(0.6)
        print("   ", json.dumps(td.js(STATE)))
    print("    hi ->", td.send("hi"), "question:", td.js("local m = GetTopModal() return m and m.name or 'none'"))
td.send("cmd", "ClearAll")
print("== the left Shift with keyboard shortcuts off and on")
for v in ("No", "Yes"):
    print(v, json.dumps(td.js(f"local k = CurrentProfile().KeyboardShortCuts local ok, e = pcall(k.Set, k, 'KeyboardShortcutsActive', '{v}') return {{ok, tostring(e), tostring((k:Get('KeyboardShortcutsActive', 1)))}}")))
    time.sleep(0.4)
    td.run("Keyboard(1, 'press', 'LeftShift')")
    time.sleep(0.4)
    print("   Shift pressed, MASTATE", td.js("return tostring(Root().MASTATE)"))
    td.run("Keyboard(1, 'release', 'LeftShift')")
    time.sleep(0.3)
    print("   let go, MASTATE", td.js("return tostring(Root().MASTATE)"))
td.js("local k = CurrentProfile().KeyboardShortCuts pcall(k.Set, k, 'KeyboardShortcutsActive', 'No') return 1")
