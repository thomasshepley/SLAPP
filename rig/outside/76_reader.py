# timeout 600
"""The Show Reader over the app's own link: start it, wait, fetch what it read in pieces, and check nothing on the console changed."""
import json
import re
import time

from fresh import fresh, STATE, TEXTS
from rigctl import lua, out, shot, Hung


def build(td, file, secs=300):
    code = open("C:/rig/files/starter/" + file, encoding="utf-8").read()
    t0 = time.time()
    print("run ->", td.run(code, 20))
    td.push.clear()
    td.send("want", "jb")
    last, n, j = None, 0, None
    while time.time() < t0 + secs:
        td.pump(0.15)
        r = td.send("hi", timeout=5)
        if not r:
            print("  THE LINK STOPPED ANSWERING, question:", lua(TEXTS))
            break
        got = [json.loads(t) for _, k, t in td.push if k == "jb"]
        td.push.clear()
        if not got or not isinstance(got[-1], dict):
            continue
        j = got[-1]
        for l in (j.get("log") or [])[n:]:
            print("  log:", l)
            n += 1
        if j.get("text") != last:
            last = j.get("text")
            print(f"  {time.time() - t0:.1f} s {j.get('done')}/{j.get('of')} {last}", flush=True)
        if j.get("running") is False and (j.get("finished") or j.get("failed")):
            print(f"  END after {time.time() - t0:.1f} s", {k: j.get(k) for k in ("finished", "failed", "result")})
            json.dump(j, open(out(f"td/{file[:-5]}.json"), "w"), indent=1)
            break
    else:
        print("  NOT FINISHED IN TIME")
    time.sleep(0.5)
    print("  afterwards:", json.dumps(lua(STATE)))
    print("  problems:", [l for l in (j.get("log") or []) if "roblem" in l] if j else None)




STATE_LUA = "local D = ...\nif D.shownFor and D.shownFor ~= '%s' then return 'failed Another TitanDeck started reading the show. Try again.' end\nif not D.shownFor then return 'failed The console has nothing read. Try again.' end\nD.shownAt = (D.so and D.so.gettime or os.time)()\nlocal j = D.job\nif j and j.name == 'Show Reader' and j.co then return 'busy ' .. tostring(j.done) .. ' ' .. tostring(j.of) .. ' ' .. tostring(j.text) end\nif D.shownFailed then return 'failed ' .. tostring(D.shownFailed) end\nif D.shown then return 'ready ' .. #D.shown end\nreturn 'failed The console has nothing read. Try again.'"
PIECE = "local D = ... if D.shownFor ~= '%s' then return '' end return (D.shown or ''):sub(%d, %d)"
DONE = "local D = ...\nif D.shownFor ~= '%s' then return '' end\nlocal j = D.job\nif j and j.name == 'Show Reader' and j.co then j.stop = true end\nD.shown, D.shownFailed, D.shownFor = nil, nil, nil\nreturn ''"
JOB = "local D = ... local j = D.job return j and (tostring(j.name) .. ' | running ' .. tostring(j.co ~= nil) .. ' | ' .. tostring(j.result or j.failed) .. ' | log ' .. #j.log) or 'no job'"
KEPT = "local D = ... return tostring(D.shown and #D.shown) .. ' ' .. tostring(D.shownFailed) .. ' ' .. tostring(D.shownFor)"
NEXT = [0]


def start(td):
    NEXT[0] += 1
    rid = "rig%03d" % NEXT[0]
    code = open("C:/rig/files/reader-live.lua", encoding="utf-8").read().replace("@ID@", rid)
    return rid, td.run(code, 20)


COUNTS = """
local p = DataPool()
local function n(h) local ok, t = pcall(function() return h:Children() end) return ok and t and #t or -1 end
local presets = 0
for _, k in ipairs(p.PresetPools:Children()) do presets = presets + n(k) end
return { groups = n(p.Groups), sequences = n(p.Sequences), macros = n(p.Macros), pages = n(p.Pages), layouts = n(p.Layouts), presets = presets,
  selected = SelectionCount(), line = CmdObj().cmdtext, show = tostring((Root().MANetSocket:Get('ShowFile'))), preview = tostring(CurrentEnvironment().name) }"""


def read(td, label, piece=4400):
    t0 = time.time()
    rid, began = start(td)
    print(f"## {label}: start ->", began, flush=True)
    size, looks = 0, 0
    while time.time() < t0 + 120:
        r = td.run(STATE_LUA % rid, 10)
        looks += 1
        if not r or r[0] != "ok":
            print("  state ->", r)
            return None
        if r[1].startswith("busy"):
            if looks < 6 or looks % 10 == 0:
                print(f"  {time.time() - t0:.2f} s {r[1]}", flush=True)
            time.sleep(0.3)
            continue
        print(f"  {time.time() - t0:.2f} s {r[1]} after {looks} looks", flush=True)
        if r[1].startswith("ready "):
            size = int(r[1][6:])
        break
    if not size:
        return None
    t1, text, pieces = time.time(), "", 0
    while len(text.encode()) < size:
        have = len(text.encode())
        r = td.run(PIECE % (rid, have + 1, have + piece), 15)
        pieces += 1
        if not r or r[0] != "ok" or not r[1]:
            print("  piece ->", r and (r[0], r[1][:80]))
            return None
        text += r[1]
    print(f"  fetched {size} bytes in {pieces} pieces, {time.time() - t1:.2f} s; whole thing {time.time() - t0:.2f} s")
    print("  done ->", td.run(DONE % rid, 10), "kept:", td.run(KEPT, 10), "then state ->", td.run(STATE_LUA % rid, 10))
    try:
        return json.loads(text)
    except ValueError as e:
        print("  NOT JSON:", e, text[:300])
        return None


def brief(d):
    if not d:
        return
    g = d["groups"]["list"]
    print("  console:", d.get("console"), "objects:", d.get("objects"))
    print("  fixtures:", len(d["fixtures"]), "first:", json.dumps(d["fixtures"][:2]))
    print("  types:", json.dumps(d["types"]["list"])[:700])
    print("  universes:", json.dumps(d["universes"])[:500])
    print("  output:", json.dumps(d["output"])[:1200])
    print("  groups:", d["groups"]["count"], json.dumps([x for x in g if x.get("mode") not in (None, "None")]))
    print("  presets:", [(p["name"], p["count"]) for p in d["presets"]])
    print("  sequences:", d["sequences"]["count"], json.dumps(d["sequences"]["list"][-1:])[:400])
    print("  macros:", d["macros"]["count"], json.dumps(d["macros"]["list"][:5])[:500])
    print("  pages:", json.dumps(d["pages"]["list"])[:1500])
    print("  layouts:", json.dumps([(l["name"], l["count"], l["elements"][:2]) for l in d["layouts"]["list"]])[:700])
    print("  rest:", {k: d[k]["count"] for k in ("matricks", "worlds", "filters", "timecodes", "timers", "plugins", "quickeys", "configurations", "appearances", "tags", "scribbles", "dataPools", "userProfiles") if k in d})


td = fresh()
print("## an empty show")
before = lua(COUNTS)
d = read(td, "the base show")
brief(d)
print("  unchanged:", lua(COUNTS) == before, json.dumps(lua(STATE)))

build(td, "tv-film-live.lua", 420)
before = lua(COUNTS)
print("before:", json.dumps(before))
d = read(td, "our film set")
if d:
    json.dump(d, open(out("td/reader.json"), "w"), indent=1)
brief(d)
after = lua(COUNTS)
print("after: ", json.dumps(after))
print("unchanged:", after == before, json.dumps(lua(STATE)))

# The build's job, with its log, is back after a read.
print("the job after a read:", td.run(JOB, 10))

# A second start while one is reading is refused, and the first still finishes.
rid, began = start(td)
other, refused = start(td)
print("## two at once: first ->", began, "second ->", refused, "kept for:", td.run(KEPT, 10))
t0 = time.time()
while time.time() < t0 + 60:
    r = td.run(STATE_LUA % rid, 10)
    if not r or not r[1].startswith("busy"):
        break
    time.sleep(0.3)
print(f"  the first after {time.time() - t0:.2f} s:", r and r[1][:60], "| the second's state:", td.run(STATE_LUA % other, 10))
print("  done ->", td.run(DONE % rid, 10), "kept:", td.run(KEPT, 10), "job:", td.run(JOB, 10))

# Stop straight after the start, as the app does when Stop is pressed or the screen is closed.
rid, began = start(td)
print("## stopped at once: start ->", began, "done ->", td.run(DONE % rid, 10), "job now:", td.run(JOB, 10))
t0 = time.time()
while time.time() < t0 + 30:
    r = td.run(JOB, 10)
    if r and "Show Reader | running true" not in r[1]:
        break
    time.sleep(0.2)
print(f"  ended after {time.time() - t0:.2f} s, job:", r, "kept:", td.run(KEPT, 10), "state:", td.run(STATE_LUA % rid, 10))

# Stopped by the link's own stop (a Stop pressed elsewhere): the reading says so, and the build's job is back.
rid, began = start(td)
td.send("stop")
t0 = time.time()
while time.time() < t0 + 30:
    r = td.run(STATE_LUA % rid, 10)
    if not r or not r[1].startswith("busy"):
        break
    time.sleep(0.2)
print("## stopped from elsewhere:", r, "job:", td.run(JOB, 10))
print("  done ->", td.run(DONE % rid, 10), "kept:", td.run(KEPT, 10))

# Parts sent out of order, the first last (as a lost packet sent again would be), through core's own put.
print("## parts out of order:", td.send("put", '2 3 "kept"'), td.send("put", '3 3  .. "!"'), td.send("put", "1 3 return "), td.send("run", "3"))

# Twice in a row, and one started while the last is still kept.
d2 = read(td, "again")
print("same as the first:", d is not None and d2 is not None and {k: v for k, v in d.items()} == {k: v for k, v in d2.items()})
# Small pieces, as a bad link would make them.
d3 = read(td, "in 700-byte pieces", 700)
print("same in small pieces:", d is not None and d3 == d)
# While a selection and a command line are there: both stay.
lua("Cmd('Fixture 1 Thru 3') CmdObj().cmdtext = 'Group' return 1")
before = lua(COUNTS)
d4 = read(td, "with a selection and a half-typed line")
after = lua(COUNTS)
print("selection and line kept:", after == before, json.dumps(after))
lua("Cmd('ClearAll') CmdObj().cmdtext = '' return 1")
SET = """
local function kids(h) local ok, t = pcall(function() return h:Children() end) return ok and t or {} end
for _, kind in ipairs(kids(Root().DeviceConfigurations.OutputStations)) do for _, s in ipairs(kids(kind)) do for _, c in ipairs(kids(s)) do
  c:Set('XLRA', %d) c:Set('XLRB', %d) return {tostring(c.XLRA), tostring(c.XLRB)} end end end return 'no station'"""
print("sockets put back ->", lua(SET % (1, 2)))
