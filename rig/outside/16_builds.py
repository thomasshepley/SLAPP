# timeout 780
"""The Showfile Starter over our link with the shipped D.start: whole builds, then stopped ones."""
import json
import re
import time

import win
from fresh import fresh, answer, STATE, TEXTS
from rigctl import lua, out, shot


def build(td, file, stop_at=None, secs=240):
    """Sends a build and follows it as the app does. stop_at: words of the step at which Stop is pressed."""
    code = open("C:/rig/files/starter/" + file, encoding="utf-8").read()
    t0 = time.time()
    print("run ->", td.run(code, 20))
    td.push.clear()
    td.send("want", "jb")
    last, n, stopped, silent = None, 0, False, 0
    while time.time() < t0 + secs:
        td.pump(0.15)
        a = time.time()
        r = td.send("hi", timeout=5)
        silent = max(silent, time.time() - a)
        if not r:
            print("  THE LINK STOPPED ANSWERING, question:", lua(TEXTS))
            break
        j = [json.loads(t) for _, k, t in td.push if k == "jb"]
        td.push.clear()
        if not j or not isinstance(j[-1], dict):
            continue
        j = j[-1]
        for l in (j.get("log") or [])[n:]:
            print("  log:", l)
            n += 1
        if j.get("text") != last:
            last = j.get("text")
            print(f"  {time.time() - t0:.1f} s {j.get('done')}/{j.get('of')} {last}", flush=True)
        if stop_at and not stopped and re.search(stop_at, str(last)):
            print("  before Stop:", json.dumps(lua(STATE)))
            print("  stop ->", td.send("stop"), "at", last)
            stopped = time.time()
        if j.get("running") is False and (j.get("finished") or j.get("failed")):
            print(f"  END after {time.time() - t0:.1f} s", {k: j.get(k) for k in ("finished", "failed", "result")},
                  f"({time.time() - stopped:.1f} s after Stop)" if stopped else "")
            json.dump(j, open(out(f"td/{file[:-5]}.json"), "w"), indent=1)
            break
    else:
        print("  NOT FINISHED IN TIME")
    print("  slowest hi:", round(silent, 2), "s")
    time.sleep(0.5)
    print("  afterwards:", json.dumps(lua(STATE)))
    print("  hi ->", td.send("hi"))
    print("  problems:", [l for l in (j.get("log") or []) if "roblem" in l] if j else None)


def made(ids):
    print("fixtures ->", json.dumps(lua("local t = {} for _, n in ipairs{%s} do local f = (ObjectList('Fixture ' .. n) or {})[1] t[#t+1] = f and {n, f.name, (f:Get('Patch', 1)), (f:Get('FixtureType', 1)), (f:Get('Mode', 1))} or {n, 'none'} end return t" % ids)))
    print("pools ->", json.dumps(lua("""local p, t = DataPool(), {}
for _, k in ipairs{'Groups', 'Sequences', 'Macros', 'MAtricks', 'Layouts', 'Pages'} do local l = {} for _, o in ipairs(p[k]:Children()) do if #l < 40 then l[#l+1] = tostring(o.no) .. ' ' .. o.name end end t[k] = l end
for _, pp in ipairs(p.PresetPools:Children()) do local l = {} for _, o in ipairs(pp:Children()) do if #l < 40 then l[#l+1] = tostring(o.no) .. ' ' .. o.name end end if #l > 0 then t['Preset ' .. pp.name] = l end end
return t"""), ensure_ascii=False))


print("===== the odd recipe exactly as shipped")
td = fresh()
build(td, "odd-live.lua")
print("===== the odd recipe with \"Robin MegaPointe\" added to its names (rig only)")
build(td, "odd-robin-live.lua")
made("101, 102")
shot("odd-end")
print("===== the film set over the link")
td = fresh()
build(td, "film-live.lua")
made("101, 106, 201, 208")
shot("film-end")

print("===== pictures of the film set")


def press_word(rx, least=0):
    at = [(t, x, y) for t, x, y in win.ocr(win.grab()) if x > least and re.search(rx, t.strip(), re.I)]
    print("  press", rx, "->", at[:3])
    if at:
        win.click(at[0][1], at[0][2])
        time.sleep(1.5)
    return bool(at)


win.click(300, 250)
time.sleep(2)
if press_word("^Data$|^Data ?Pools$|^Pools$"):
    shot("film-add-pools")
    press_word("^Groups?$")
shot("film-groups")
if press_word("^Preset$", 1820):
    time.sleep(1.5)
    shot("film-presets")
if press_word("^Fixture$", 1820):
    time.sleep(1.5)
    print("phaser ->", json.dumps(lua("""
for _, pp in ipairs(DataPool().PresetPools:Children()) do for _, o in ipairs(pp:Children()) do local n = o.name:lower()
  if pp.name == 'All 1' and (n:find('wave') or n:find('sine') or n:find('chase')) then
    return {o:ToAddr(), o.name, (Cmd('Fixture 101 Thru 106')), (Cmd('At 50')), (Cmd('At ' .. o:ToAddr()))} end end end return 'no phaser found'""")))
    for n in range(3):
        shot(f"film-phaser-{n + 1}")
        time.sleep(0.4)
    lua("return Cmd('ClearAll')")
answer(["Cancel", "Ok", "OK"], 4)

for label, at in (("while patching", "^Patching"), ("in Preview, making effects", "^Making effects")):
    print("===== the film set, Stop pressed", label)
    td = fresh()
    build(td, "film-stop-live.lua", at)
    made("101, 106")
    # The next one wants the name again.
    print("deleted ->", lua("return {os.remove(GetPath(Enums.PathType.Showfiles) .. '/Film stopped.show')}") if "Patching" in at else "kept")

print("===== a plain waiting job, Stop pressed")
td = fresh()
print("run ->", td.run("local D = ... D.start('rig', function(wait, note, log) for i = 1, 100 do wait(0.1) note(i, 100, 'step') Cmd('Fixture 1') end return 'all done' end) return 'started'"))
time.sleep(1.5)
print("stop ->", td.send("stop"))
time.sleep(0.6)
print("job ->", json.dumps(td.js("local j = D and D.job or TD.job return {running = j.co ~= nil, done = j.done, failed = tostring(j.failed), finished = tostring(j.finished)}")))
print("afterwards ->", json.dumps(lua(STATE)), "hi ->", td.send("hi"))
