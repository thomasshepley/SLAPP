"""Runs a list of (name, lua) steps in MA3, either each inside a coroutine resumed by the Timer (D.start, as the
Showfile Starter does) or directly in the Timer callback, and prints what each returned."""
import json
import time

PRE = """
local D = ...
local lib = D.lib
local function dest() local d = CmdObj().Destination return d and d:ToAddr() end
local function at(s) return (ObjectList(s) or {})[1] end
local function kids(o) return o and #o:Children() end
local function show(o, k) return o and tostring((o:Get(k, Enums.Roles.Display))) end
local steps = {}
RIGR = {}
"""
POST = """
local function one(s)
  local r = table.pack(pcall(s[2]))
  local v = {}
  for i = 2, r.n do v[#v + 1] = RIG.js(r[i]) end
  RIGR[#RIGR + 1] = s[1] .. ' -> ' .. (r[1] and '' or 'ERROR ') .. table.concat(v, ', ')
end
"""
CO = POST + """
D.start('rig', function(wait) for _, s in ipairs(steps) do one(s) wait(s[3]) end RIGR.over = true end)
"""
TM = POST + """
local i = 0
local function nxt() i = i + 1 local s = steps[i] if not s then RIGR.over = true return end one(s) Timer(nxt, s[3], 1) end
nxt()
"""


def run(td, steps, coroutine=True, timeout=60):
    code = PRE
    for s in steps:
        name, lua_, wait = (s + (0.25,))[:3]
        code += f"steps[#steps+1] = {{{json.dumps(name)}, function() {lua_} end, {wait}}}\n"
    r = td.run(code + (CO if coroutine else TM))
    print("##", "inside a coroutine (D.start)" if coroutine else "directly in the Timer callback", "| start:", r)
    if not r or r[0] != "ok":
        return
    end, seen = time.time() + timeout, 0
    while time.time() < end:
        time.sleep(0.3)
        g = td.js(f"local t = {{}} for i = {seen + 1}, #RIGR do t[#t+1] = RIGR[i] end return {{l = t, over = RIGR.over, failed = D.job and D.job.failed}}")
        if not isinstance(g, dict):
            print("   no answer:", g)
            continue
        for l in g.get("l") or []:
            print("  ", l)
            seen += 1
        if g.get("over") or (coroutine and g.get("failed")):
            print("   end", g.get("failed") or "")
            return
    print("   NOT FINISHED after", seen, "steps")
