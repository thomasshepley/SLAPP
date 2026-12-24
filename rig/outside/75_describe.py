# timeout 600
"""A read-only description of the show that is open, tried on our own film set, and what one of each kind of thing has for properties."""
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




def say(label, code, wait=0.0, timeout=60):
    if wait:
        time.sleep(wait)
    t0 = time.time()
    try:
        r = lua(code, timeout)
    except Hung:
        r = "HUNG"
    except Exception as e:  # noqa: BLE001
        r = f"FAILED {e!r}"
    print(f"## {label} ({time.time() - t0:.1f} s)\n{json.dumps(r, indent=1) if not isinstance(r, str) else r}\n", flush=True)
    return r


RUN = """local h = io.open('C:/rig/files/describe.lua', 'r') local code = h:read('a') h:close()
local d = assert(load(code))()
local t0 = os.clock() local r = d() r.took = os.clock() - t0 return r"""
ONE = """
local function first(h) local ok, t = pcall(function() return h:Children() end) return ok and t and t[1] or nil end
local function props(o) if o == nil then return 'none' end local t = P.props(o, 120) t._class = tostring(o:GetClass()) t._kids = #(o:Children() or {}) return t end
local p, live = DataPool(), ShowData().LivePatch
local seq = p.Sequences:Children()[2] or first(p.Sequences)
local cue = seq and seq:Children()[3] or nil
local lay = p.Layouts:Children()[2] or first(p.Layouts)
local function fixture(h) for _, f in ipairs(h:Children() or {}) do if f:GetClass() == 'Fixture' and f.FID then return f end end end
local fx
for _, s in ipairs(live.Stages:Children()) do fx = fx or fixture(s.Fixtures) end
local g = p.Groups:Children()[1]
local data = g and g.SelectionData
local entry = {}
if data and data[1] then for k, v in pairs(data[1]) do entry[tostring(k)] = tostring(v) end end
local what = { %s }
return what"""
PARTS = [
    ("a fixture and a group", "fixture = props(fx), group = props(g), selectionEntry = entry, selectionCount = data and #data"),
    ("a sequence, a cue and its part", "sequence = props(seq), cue = props(cue), part = props(cue and first(cue))"),
    ("a macro and its line, a preset", "macro = props(first(p.Macros)), line = props(first(first(p.Macros))), preset = props(first(p.PresetPools:Children()[1])), presetPool = props(p.PresetPools:Children()[1])"),
    ("a page, an executor, a layout and its element", "page = props(p.Pages:Children()[2] or first(p.Pages)), executor = props(first(p.Pages:Children()[2] or first(p.Pages))), layout = props(lay), element = props(first(lay))"),
    ("a universe, an sACN line, a fixture type and its mode", "universe = props(live.DmxUniverses:Children()[1]), sacn = props(first(Root().DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect)), ftype = props(live.FixtureTypes:Children()[2]), mode = props(first(live.FixtureTypes:Children()[2].DMXModes))"),
    ("the pools a show has", "pools = P.kids(p), showData = P.kids(ShowData()), station = props(first(first(Root().DeviceConfigurations.OutputStations)))"),
]

td = fresh()
build(td, "tv-film-live.lua", 420)
r = say("describe our own film set", RUN, timeout=120)
if isinstance(r, dict):
    json.dump(r, open(out("td/describe.json"), "w"), indent=1)
    print("size as JSON:", len(json.dumps(r)), "characters;", r.get("objects"), "objects read in", r.get("took"), "s")
for label, what in PARTS:
    say(label, ONE % what)
print("afterwards:", json.dumps(lua(STATE)))
SET = """
local function kids(h) local ok, t = pcall(function() return h:Children() end) return ok and t or {} end
for _, kind in ipairs(kids(Root().DeviceConfigurations.OutputStations)) do for _, s in ipairs(kids(kind)) do for _, c in ipairs(kids(s)) do
  c:Set('XLRA', %d) c:Set('XLRB', %d) return {tostring(c.XLRA), tostring(c.XLRB)} end end end return 'no station'"""
print("sockets put back ->", lua(SET % (1, 2)))
