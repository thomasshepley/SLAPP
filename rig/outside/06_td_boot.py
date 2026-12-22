# timeout 150
"""Our boot.lua over one OSC command, then core.lua over its own port; Timer rate."""
import json
import time

from rigctl import lua, out
from td import TD, connect, loader, osc, start

cmds = loader(8800, "rig1")
print("sizes of the OSC commands:", [len(c) + 6 for c in cmds])
t = time.time()
start(8800, "rig1")
td = TD("rig1", 8800)
r = td.send("hi", timeout=8)
print("hi ->", r, "after", round(time.time() - t, 2), "s")
if not r:
    print("TD now:", lua("return {TD = TD ~= nil, live = TD and TD.live, port = TD and TD.port, TDB = TDB ~= nil}"), "last command:", lua("return CmdObj().lastcommand"))
    td = connect("rig1")
print("a second device on a second start:", start(8800, "rig2") or TD("rig2", td.port).send("hi", timeout=5))
t = time.time()
print("core.lua ->", td.run(open("C:/rig/files/td/core.lua", encoding="utf-8").read()), round(time.time() - t, 2), "s")
print("hi ->", td.send("hi"))
print("what the Timer context has:", json.dumps(td.js("""
local t = {}
local function has(n, f, ...) local ok, v = pcall(f, ...) t[n] = ok and (v == nil and 'nil' or tostring(v)) or 'ERROR ' .. tostring(v) end
has('CmdObj', CmdObj) has('DataPool', DataPool) has('CurrentUser', CurrentUser) has('CurrentProfile', CurrentProfile)
has('CurrentExecPage', CurrentExecPage) has('SelectedSequence', SelectedSequence) has('SelectionCount', SelectionCount)
has('ObjectList', function() return #ObjectList('Page 1') end) has('Programmer', Programmer) has('Patch', Patch)
has('yieldable', coroutine.isyieldable) has('hook', function() return debug and tostring(debug.gethook()) end)
local co = {}
local c = coroutine.create(function()
  local keep = t t = co
  has('CmdObj', CmdObj) has('DataPool', DataPool) has('CurrentUser', CurrentUser) has('CurrentProfile', CurrentProfile)
  has('CurrentExecPage', CurrentExecPage) has('SelectedSequence', SelectedSequence) has('SelectionCount', SelectionCount)
  has('ObjectList', function() return #ObjectList('Page 1') end) has('Programmer', Programmer) has('Patch', Patch)
  has('Cmd', Cmd, 'SetUserVariable "rigco" "1"') has('GetVar', function() return GetVar(UserVars(), 'rigco') end)
  has('ShowData', ShowData) has('Root', Root)
  t = keep
end)
local ok, e = coroutine.resume(c)
return {timer = t, coroutine = co, resumed = ok, err = e and tostring(e)}
"""), indent=1))
td.run("""local D = ...
local g = D.so.gettime
RIGbeat = {n = 0, t0 = g(), last = g(), max = 0, over100 = 0, over300 = 0, work = 0, workmax = 0}
local b, S = D.beat, RIGbeat
D.beat = function(now)
  local d = now - S.last
  S.last = now S.n = S.n + 1
  if d > S.max then S.max = d S.maxat = now - S.t0 end
  if d > 0.1 then S.over100 = S.over100 + 1 end
  if d > 0.3 then S.over300 = S.over300 + 1 end
  local a = g() b(now) a = g() - a
  S.work = S.work + a S.workmax = math.max(S.workmax, a)
end""")
READ = "local S = RIGbeat return {per_second = S.n / (S.last - S.t0), secs = S.last - S.t0, longest_gap = S.max, at = S.maxat, over_100ms = S.over100, over_300ms = S.over300, mean_work_ms = S.work / S.n * 1000, max_work_ms = S.workmax * 1000}"
RESET = "local g = require('socket').gettime() for k in pairs(RIGbeat) do RIGbeat[k] = 0 end RIGbeat.t0 = g RIGbeat.last = g"


def frames(secs):
    lua("RIGf = 0 RIGfon = true local function f() RIGf = RIGf + 1 if RIGfon then Timer(f, 0, 1) end end f()")
    a = time.time()
    while time.time() - a < secs:
        td.pump(0.2)
        if int(time.time() - a) % 3 == 0:
            td.send("hi")
    return round(lua("RIGfon = false return RIGf") / (time.time() - a), 1)


print("tick idle, 14 s (past one re-arm):", frames(14), "zero-Timers a second;", td.js(READ))
td.js(RESET)
got = td.want("st en ex cu ms jb", 5)
for k, v in got.items():
    print(k, len(v), v[:700])
    open(out(f"td/empty-show-{k}.json"), "w", encoding="utf-8").write(v)
print("tick with everything wanted:", frames(14), "zero-Timers a second;", td.js(READ))
td.js(RESET)
one = " ".join(l.strip() for l in open("C:/rig/files/td/boot.lua", encoding="utf-8").read().split("\n") if l.strip() and not l.strip().startswith("--"))
print("the whole boot.lua as ONE command,", len(one) + 40, "bytes:")
osc("/cmd", f'Lua "RIG1=load([==[{one}]==]) and #[==[{one[:10]}]==]"')
time.sleep(1)
print("   compiled:", lua("return RIG1"))
print("handing over on port", td.port)
open("C:/rig/state/td_port.txt", "w").write(str(td.port))
