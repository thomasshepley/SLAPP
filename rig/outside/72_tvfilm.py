# timeout 1100
"""The TV & Film default on the real thing: 17 universes and no lights, the film set on them, and more masters than one page holds."""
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


LOOK = """
local function kids(h) local ok, t = pcall(function() return h:Children() end) return ok and t or {} end
local function shown(h, k) local ok, v = pcall(function() return (h:Get(k, Enums.Roles.Display)) end) return ok and v ~= nil and tostring(v) or nil end
local r = { sockets = {}, sacn = {}, names = {}, pages = {}, groups = {} }
for _, kind in ipairs(kids(Root().DeviceConfigurations.OutputStations)) do for _, s in ipairs(kids(kind)) do for _, c in ipairs(kids(s)) do
  r.sockets[#r.sockets + 1] = tostring(s.name) .. ': A=' .. tostring(shown(c, 'XLRA')) .. ' B=' .. tostring(shown(c, 'XLRB')) .. ' C=' .. tostring(shown(c, 'XLRC'))
    .. ' modes ' .. tostring(shown(c, 'ModeA')) .. '/' .. tostring(shown(c, 'ModeB')) .. '/' .. tostring(shown(c, 'ModeC')) end end end
local node = Root().DeviceConfigurations.DMXProtocols.sACN
r.sacnOut = shown(node, 'Out')
for _, l in ipairs(kids(node.sACNDataCollect)) do
  r.sacn[#r.sacn + 1] = 'local ' .. tostring(shown(l, 'LocalUniverse')) .. ' amount ' .. tostring(shown(l, 'Amount')) .. ' as ' .. tostring(shown(l, 'sACNUniverse')) .. ' ' .. tostring(shown(l, 'Mode')) .. ' enabled ' .. tostring(shown(l, 'Enabled')) end
local u = ShowData().LivePatch.DmxUniverses:Children()
for _, n in ipairs{1, 2, 6, 7, 10, 11, 17, 18} do r.names[#r.names + 1] = n .. ': ' .. tostring(u[n].name) end
for _, p in ipairs(DataPool().Pages:Children()) do
  local l = {}
  for _, x in ipairs(kids(p)) do
    local o = x.Object
    local ok, f = pcall(function() return x:GetFader({ token = 'FaderMaster' }) end)
    l[#l + 1] = tostring(x.no) .. ' ' .. tostring(o and o.name) .. ' | fader ' .. tostring(shown(x, 'Fader')) .. ' | key ' .. tostring(shown(x, 'KeyPress')) .. ' | at ' .. tostring(ok and f)
  end
  r.pages[#r.pages + 1] = { tostring(p.no) .. ' ' .. tostring(p.name), l }
end
for _, g in ipairs(DataPool().Groups:Children()) do if #r.groups < 140 then r.groups[#r.groups + 1] = tostring(g.no) .. ' ' .. g.name end end
return r"""
SET = """
local function kids(h) local ok, t = pcall(function() return h:Children() end) return ok and t or {} end
for _, kind in ipairs(kids(Root().DeviceConfigurations.OutputStations)) do for _, s in ipairs(kids(kind)) do for _, c in ipairs(kids(s)) do
  c:Set('XLRA', %d) c:Set('XLRB', %d) return {tostring(c.XLRA), tostring(c.XLRB)} end end end return 'no station'"""
LINES = "local n = 0 for _, l in ipairs(Root().DeviceConfigurations.DMXProtocols.sACN.sACNDataCollect:Children()) do n = n + 1 end return n"


def look(label):
    try:
        r = lua(LOOK, 40)
    except Hung:
        r = "HUNG"
    print(f"## {label}\n{json.dumps(r, indent=1)}\n", flush=True)


print("===== 1. TV & Film as it comes: 17 universes, no lights. Sockets A and B start on 30 and 31.")
td = fresh()
print("sACN lines before ->", lua(LINES))
print("sockets set to ->", lua(SET % (30, 31)))
build(td, "tv-bare-live.lua")
look("after the bare build")
shot("tv-bare-end")

print("===== 2. after loading the base show again: do the sockets and lines stay?")
td = fresh()
look("the base show again")
print("sockets put back ->", lua(SET % (1, 2)))

print("===== 3. the film set on the TV & Film universes")
build(td, "tv-film-live.lua")
look("after the film set")
shot("tv-film-end")

print("===== 4. sixteen kinds of dimmer: masters on two pages")
td = fresh()
build(td, "tv-many-live.lua", 420)
look("after sixteen kinds")
shot("tv-many-end")
print("sockets put back ->", lua(SET % (1, 2)))
