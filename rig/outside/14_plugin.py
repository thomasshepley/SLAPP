# timeout 330
"""The Showfile Starter as a plugin from the library folder, with its real Build button."""
import json
import os
import time

from rigctl import lua, out, shot, Hung

LOG = "C:/rig/state/plugin.txt"
MODAL = "local m = GetTopModal() return m and {m:GetClass(), m.name} or 'none'"
TEXTS = """
local out = {}
local function walk(h, d) if d > 9 or #out > 60 then return end for _, c in ipairs(h:UIChildren() or {}) do local ok, t = pcall(function() return c.Text end) if ok and t and t ~= '' then out[#out + 1] = c:GetClass() .. ': ' .. tostring(t) end walk(c, d + 1) end end
local m = GetTopModal() if not m then return 'none' end walk(m, 0) return out"""
PRESS = """
local hit
local function walk(h, d) if d > 9 then return end for _, c in ipairs(h:UIChildren() or {}) do if c:GetClass() == 'Button' and c.Text == '%s' then hit = c end walk(c, d + 1) end end
local m = GetTopModal() if not m then return 'no question' end walk(m, 0)
if not hit then return 'no such button' end
local r, d = hit:Get('AbsRect'), m:GetDisplayIndex() local x, y = math.floor(r.x + r.w / 2), math.floor(r.y + r.h / 2)
Mouse(d, 'move', x, y) Mouse(d, 'press', 'Left') Mouse(d, 'release', 'Left') return {x, y}"""


def q(label, code, wait=0.0):
    r = lua(code)
    print(label, "->", json.dumps(r))
    time.sleep(wait)
    return r


# Back to the show as it was before the other build: both want fixture 101 at 1.001.
q("LoadShow", "return CmdIndirect('LoadShow \"TD Probe\"')", 4)
shot("plugin-loadshow")
for _ in range(20):
    try:
        t = lua(TEXTS, 5)
        if t == "none":
            break
        print("question:", json.dumps(t))
        for b in ("Don't Save", "No", "Load", "OK", "Ok", "Yes"):
            if any(x.lower() == "button: " + b.lower() for x in t):
                q("press " + b, PRESS % b.replace("'", "\\'"), 2)
                break
    except Hung:
        print("Lua is not answering yet")
    time.sleep(2)
q("show", "return tostring((Root().MANetSocket:Get('ShowFile')))")
q("fixture 101", "local f = (ObjectList('Fixture 101') or {})[1] return f and f.name or 'none'")
q("copy what it prints", """
RIGP = RIGP or Printf
Printf = function(...) local f = io.open('%s', 'a') f:write(tostring((...)) .. '\\n') f:close() return RIGP(...) end return 'ok'""" % LOG)
q("import", "return Cmd('Import Plugin Library \"titandeck_starter_film_set.xml\" At Plugin 900 /NoConfirmation')", 1)
q("run it", "return CmdIndirect('Plugin 900')", 3)
q("question", TEXTS)
q("press Build", PRESS % "Build", 1)
seen, last, end = 0, None, time.time() + 230
while time.time() < end:
    time.sleep(1.5)
    try:
        ls = open(LOG, encoding="utf-8", errors="replace").read().split("\n")
    except OSError:
        ls = []
    for l in ls[seen:-1]:
        print("  ", l)
    seen = max(seen, len(ls) - 1)
    try:
        t = lua(TEXTS, 8)
    except Hung:
        print("   (Lua did not answer for 8 s)")
        continue
    if t != last:
        last = t
        print("   on screen:", json.dumps(t))
        shot("plugin-run")
    if t != "none" and any("finished" in x or "stopped" in x for x in t):
        break
shot("plugin-end")
q("close it", PRESS % "Ok", 2)
q("question", MODAL)
q("show", "return tostring((Root().MANetSocket:Get('ShowFile')))")
q("fixtures", "local t = {} for _, n in ipairs{101, 106, 201, 208} do local f = (ObjectList('Fixture ' .. n) or {})[1] t[#t+1] = f and {n, f.name, (f:Get('Patch', 1)), (f:Get('Mode', 1))} or {n, 'none'} end return t")
q("pools", """local p, t = DataPool(), {}
for _, k in ipairs{'Groups', 'Sequences', 'Macros', 'MAtricks', 'Layouts', 'Pages', 'Plugins'} do t[k] = #p[k]:Children() end
for _, pp in ipairs(p.PresetPools:Children()) do t['Preset ' .. pp.name] = #pp:Children() end return t""")
