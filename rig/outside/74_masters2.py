# timeout 600
"""The film set again: each master in a master mode of its own, and the macro that puts them all back up."""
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



SET = """
local function kids(h) local ok, t = pcall(function() return h:Children() end) return ok and t or {} end
for _, kind in ipairs(kids(Root().DeviceConfigurations.OutputStations)) do for _, s in ipairs(kids(kind)) do for _, c in ipairs(kids(s)) do
  c:Set('XLRA', %d) c:Set('XLRB', %d) return {tostring(c.XLRA), tostring(c.XLRB)} end end end return 'no station'"""
MODES = """
local function shown(h, k) local ok, v = pcall(function() return (h:Get(k, Enums.Roles.Display)) end) return ok and v ~= nil and tostring(v) or nil end
local r = { groups = {}, executors = {}, macros = {} }
for _, g in ipairs(DataPool().Groups:Children()) do
  local ok, f = pcall(function() return g:GetFader({ token = 'FaderMaster' }) end)
  local m = shown(g, 'Mode')
  if m ~= 'None' or #r.groups < 4 then r.groups[#r.groups + 1] = tostring(g.no) .. ' ' .. tostring(g.name) .. ' | mode ' .. tostring(m) .. ' | at ' .. tostring(ok and f) end end
for _, p in ipairs(DataPool().Pages:Children()) do for _, x in ipairs(p:Children()) do
  local o = x.Object
  r.executors[#r.executors + 1] = tostring(p.no) .. '.' .. tostring(x.no) .. ' ' .. tostring(o and o.name) .. ' | fader ' .. tostring(shown(x, 'Fader')) .. ' | key ' .. tostring(shown(x, 'KeyPress')) end end
for _, m in ipairs(DataPool().Macros:Children()) do
  local l = {} for _, c in ipairs(m:Children()) do l[#l + 1] = tostring(shown(c, 'Command')) end
  if #r.macros < 6 or tostring(m.name):find('Master') then r.macros[#r.macros + 1] = tostring(m.no) .. ' ' .. tostring(m.name) .. ': ' .. table.concat(l, ' ; ') end end
return r"""
LEVELS = """
local t = {} for _, g in ipairs(DataPool().Groups:Children()) do
  local ok, m = pcall(function() return (g:Get('Mode', Enums.Roles.Display)) end)
  if ok and tostring(m) ~= 'None' then local ok2, f = pcall(function() return g:GetFader({ token = 'FaderMaster' }) end) t[#t + 1] = tostring(g.name) .. '=' .. tostring(ok2 and f) end end
return t"""


def say(label, code, wait=0.0):
    if wait:
        time.sleep(wait)
    try:
        r = lua(code, 40)
    except Hung:
        r = "HUNG"
    except Exception as e:  # noqa: BLE001
        r = f"FAILED {e!r}"
    print(f"## {label}\n{json.dumps(r, indent=1) if not isinstance(r, str) else r}\n", flush=True)
    return r


td = fresh()
build(td, "tv-film-live.lua", 420)
say("groups with a master mode, executors, macros", MODES)
say("pull two masters down by command", """local n = 0 for _, g in ipairs(DataPool().Groups:Children()) do
  if tostring(g.name) == 'Softs' then Cmd('FaderMaster Group ' .. g.no .. ' At 30') n = n + 1 end
  if tostring(g.name) == 'Wireless' then Cmd('FaderMaster Group ' .. g.no .. ' At 55') n = n + 1 end end return n""")
say("levels after", LEVELS, wait=1.0)
say("run the macro", """for _, m in ipairs(DataPool().Macros:Children()) do if tostring(m.name) == 'Masters at Full' then Cmd('Macro ' .. m.no) return 'ran Macro ' .. m.no end end return 'no such macro'""")
say("levels after the macro", LEVELS, wait=1.5)
shot("masters-end")
print("sockets put back ->", lua(SET % (1, 2)))
