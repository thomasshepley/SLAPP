# timeout 420
"""The Showfile Starter's assumptions, then a whole build, over our own link."""
import json
import os
import shutil
import time

from rigctl import lua, out, shot
from td import connect

td = connect()
MODAL = "local m = GetTopModal() return m and {m:GetClass(), m.name} or 'none'"
D = "local d = CmdObj().Destination return d and d:ToAddr()"
SHOW = "return tostring((Root().MANetSocket:Get('ShowFile')))"


def q(label, code, wait=0.0):
    r = td.js(code)
    print(label, "->", json.dumps(r))
    time.sleep(wait)
    return r


print("== 1. SaveShow under a new name")
q("show before", SHOW)
q("CmdIndirect SaveShow", "return CmdIndirect('SaveShow \"TD Probe\"')", 1.5)
q("question", MODAL)
shot("saveshow-question")
q("its texts", """
local out = {}
local function walk(h, d)
  if d > 9 or #out > 60 then return end
  for _, c in ipairs(h:UIChildren() or {}) do
    local ok, t = pcall(function() return c.Text end)
    if ok and t and t ~= '' then out[#out + 1] = c:GetClass() .. ': ' .. tostring(t) end
    walk(c, d + 1)
  end
end
local m = GetTopModal() if not m then return 'no question' end
walk(m, 0) return {display = m:GetDisplayIndex(), texts = out}""")
if q("still open", MODAL) != "none":
    # starter.lua's own answer(): find OK, press it with Mouse()
    q("press OK the Starter's way", """
local ok
local function walk(h, d)
  if d > 9 then return end
  for _, c in ipairs(h:UIChildren() or {}) do
    if c:GetClass() == 'Button' and tostring(c.Text):upper() == 'OK' then ok = c end
    walk(c, d + 1)
  end
end
local m = GetTopModal() walk(m, 0)
if not ok then return 'no OK button' end
local r, d = ok:Get('AbsRect'), m:GetDisplayIndex()
local x, y = math.floor(r.x + r.w / 2), math.floor(r.y + r.h / 2)
Mouse(d, 'move', x, y) local fine, e = pcall(Mouse, d, 'press', 'Left') Mouse(d, 'release', 'Left')
return {x, y, d, fine, tostring(e)}""", 3)
    shot("saveshow-after-ok")
    q("question now", MODAL)
q("show after", SHOW)
q("NeedShowSave", "return NeedShowSave()")

print("== 2. collisions")
q("CheckFIDCollision(9001,1), (1,1), (101,1)", "return {CheckFIDCollision(9001, 1), tostring(CheckFIDCollision(1, 1)), tostring(CheckFIDCollision(101, 1))}")

print("== 3. into the patch and out")
q("in", "return CmdIndirect('ChangeDestination \"ShowData\".\"Patch\"')", 1)
q("there", "local sd = ShowData() return {dest = CmdObj().Destination:ToAddr(), patch = Patch():ToAddr(), is_copy = Patch():Addr() == sd.Patch:Addr(), n = sd.Patch:Count()}")
q("out", "return CmdIndirect('ChangeDestination Root')", 1)
q("back", "local sd = ShowData() return {dest = CmdObj().Destination:ToAddr(), patch = Patch():ToAddr(), is_live = Patch():Addr() == sd.LivePatch:Addr(), n = sd.Patch:Count()}")
q("question", MODAL)
shot("after-patch")

print("== 4. a preset made in Preview")
VAL = "local u = GetUIChannelIndex(ObjectList('Fixture 1')[1]:Get('SubfixtureIndex') or 0, GetAttributeIndex('Dimmer')) return {ui = u, value = u and GetRTChannel and tostring(GetRTChannel(GetUIChannel(u).rt_channel or 0)) or 'n/a'}"
for c in ("Preview On", "Fixture 1 At 50",
          'Store Preset 1.900 /Programmer /Active /Universal /Embed "No" /MAtricks "No" /KeepActivation "No" /NoConfirmation',
          "ClearAll", "Preview Off"):
    q(c, f"return Cmd({json.dumps(c)})", 0.4)
q("preset 1.900", "local p = ObjectList('Preset 1.900')[1] return p and {p.name, p:ToAddr(), GetPresetData(p, false, false)} or 'none'")
q("question", MODAL)
q("environment and programmer", "return {tostring(CurrentEnvironment and CurrentEnvironment().name), SelectionCount()}")

print("== 5. speed master on a sequence")
q("SpeedMaster", "local s = DataPool().Sequences[1] s:Set('SpeedMaster', 'Speed1') return {s.name, (s:Get('SpeedMaster', Enums.Roles.Display)), tostring((s:Get('SpeedMaster')))}")

print("== 6. a layout")
q("groups", "local t = {} for _, g in ipairs(DataPool().Groups:Children()) do t[#t+1] = {g.no, g.name} end return t")
q("group 1 if missing", "if not ObjectList('Group 1')[1] then Cmd('Fixture 1 Thru 5') local r = Cmd('Store Group 1 \"Dims\" /NoConfirmation') Cmd('ClearAll') return r end return 'there'")
q("layout", "return {Cmd('Store Layout 900 /NoConfirmation'), Cmd('Assign Group 1 At Layout 900'), #DataPool().Layouts[900]:Children()}")

print("== 7. the plugin from the library folder")
dest = lua("return GetPath(Enums.PathType.Library)").replace("\\", "/") + "/datapools/plugins"
os.makedirs(dest, exist_ok=True)
for f in ("titandeck_starter_film_set.xml", "titandeck_starter_film_set.lua"):
    shutil.copy("C:/rig/files/starter/" + f, dest)
print("copied to", dest)
q("import", "return Cmd('Import Plugin Library \"titandeck_starter_film_set.xml\" At Plugin 900')", 1)
q("plugin 900", "local p = ObjectList('Plugin 900')[1] return p and {p.name, #p:Children(), p[1] and p[1]:Get('Installed', 1), p[1] and #tostring(p[1].FileContent or '')} or 'none'")
FIX = "local n = 0 local function w(f) for _, c in ipairs(f:Children() or {}) do n = n + 1 w(c) end end w(ShowData().LivePatch.Stages[1].Fixtures) return n"
before = q("fixtures before", FIX)
q("run it", "return CmdIndirect('Plugin 900')", 3)
q("question", MODAL)
shot("plugin-question")
q("Escape", "Keyboard(1, 'press', 'Escape') Keyboard(1, 'release', 'Escape') return 'sent'", 2)
q("question after Escape", MODAL)
shot("plugin-cancelled")
q("fixtures after", FIX)

print("== 8. the whole build")
code = open("C:/rig/files/starter/odd-live.lua", encoding="utf-8").read()
print("run ->", td.run(code, 20))
td.send("want", "jb")
last, n, end = None, 0, time.time() + 270
while time.time() < end:
    td.pump(1)
    td.send("hi", timeout=1)
    j = [json.loads(t) for _, k, t in td.push if k == "jb"]
    td.push.clear()
    if not j:
        continue
    j = j[-1]
    for l in (j.get("log") or [])[n:]:
        print("  log:", l)
        n += 1
    if j.get("text") != last:
        last = j.get("text")
        print(f"  {j.get('done')}/{j.get('of')} {last}")
        shot("build-" + "".join(c if c.isalnum() else "_" for c in str(last))[:30])
        if q("  question", MODAL) != "none":
            shot("build-question")
    if not j.get("running"):
        print("  END", {k: j.get(k) for k in ("finished", "failed", "result")})
        json.dump(j, open(out("td/odd-build.json"), "w"), indent=1)
        break
else:
    print("  NOT FINISHED IN TIME")
shot("build-end")
q("question", MODAL)
q("fixtures 101/102", "local t = {} for _, n in ipairs{101, 102} do local f = ObjectList('Fixture ' .. n)[1] t[#t+1] = f and {f.name, (f:Get('Patch', 1)), (f:Get('FixtureType', 1)), (f:Get('Mode', 1))} or 'none' end return t")
q("pools", """local p, t = DataPool(), {}
for _, k in ipairs{'Groups', 'Sequences', 'Macros', 'MAtricks', 'Layouts', 'Pages', 'Worlds', 'Plugins'} do local l = {} for _, o in ipairs(p[k]:Children()) do if #l < 40 then l[#l+1] = tostring(o.no) .. ' ' .. o.name end end t[k] = l end
for _, pp in ipairs(p.PresetPools:Children()) do local l = {} for _, o in ipairs(pp:Children()) do if #l < 40 then l[#l+1] = tostring(o.no) .. ' ' .. o.name end end if #l > 0 then t['Preset ' .. pp.name] = l end end
return t""")
q("show", SHOW)
